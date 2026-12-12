/// All problems with a game definition, reported at once.
public struct BootstrapError: Error, CustomStringConvertible {
    /// Every problem found in the game definition.
    public let diagnostics: [String]

    /// A human-readable summary listing every diagnostic.
    public var description: String {
        """
        Gnusto: the game definition is invalid (\(diagnostics.count) problem(s)):
        \(diagnostics.map { "  • \($0)" }.joined(separator: "\n"))
        """
    }
}

/// Builds the immutable `GameDefinition` and initial `WorldState` from a
/// `Game` instance: Mirror discovery, map and rules registration, and
/// validation.
enum Bootstrap {
    /// Boots `game` on a stack this package sizes.
    ///
    /// The signature is the one every caller already uses; what changed is where the
    /// work happens. ``buildCore(_:)`` reads every declaration the game and its
    /// bundles make, and how much stack that costs scales with the whole declaration
    /// surface. Dungeon's debug build comes close to the 512 KB a Swift Testing
    /// cooperative thread has; `GNUSTO_STACK_REPORT` prints the current figure. See
    /// ``DeepStack`` for what issue #174 cost before this hop existed.
    ///
    /// - Parameter game: the game to build.
    /// - Throws: `BootstrapError` if the game definition is invalid, rethrown on the
    ///   calling thread exactly as it was raised on the worker.
    /// - Returns: the immutable definition and the initial world state.
    static func build(_ game: some Game) throws -> (GameDefinition, WorldState) {
        let outcome = try DeepStack.run(measuringStack: StackReport.isEnabled()) {
            try buildCore(game)
        }
        if let line = StackReport.line(for: outcome.reading, game: "\(type(of: game))") {
            writeToStandardError(line)
        }
        return outcome.value
    }

    /// The bootstrap proper, on whatever stack it is called on: Mirror discovery,
    /// map and rules registration, and validation.
    ///
    /// Separate from ``build(_:)`` so a probe can measure it without the hop
    /// measuring itself. Everything else should call ``build(_:)``.
    static func buildCore(_ game: some Game) throws -> (GameDefinition, WorldState) {
        var diagnostics: [String] = []
        var registry = Registry()
        var locations: [EntityID: LocationDefinition] = [:]
        var items: [EntityID: ItemDefinition] = [:]
        var globals: [EntityID: GlobalDefinition] = [:]
        var declaredBy: [EntityID: String] = [:]
        var duplicateDeclarations: [EntityID: [String]] = [:]

        // The game's content bundles as written, read once so every phase below
        // sees the same bundle instances — and therefore the same reference
        // tokens the bundles' own map/rules reference.
        let listedModules = game.content.modules
        let listedNamespaces = Set(listedModules.map(\.namespace))

        // The identity of each listed bundle: the reference tokens its own
        // declarations minted. See ``declarationTokens(of:)`` for why that is
        // the only identity a `GameContent` value has.
        let listedFingerprints = listedModules.map(Self.declarationTokens(of:))
        let registeredFingerprints = Set(listedFingerprints)

        // Group the listing by namespace, then by identity, and the three ways
        // one namespace comes to hold more than one listing separate cleanly.
        // Each was previously reported as the third.
        var duplicatedListings: Set<Int> = []
        let byNamespace =
            listedNamespaces.count < listedModules.count
            ? Dictionary(grouping: listedModules.indices, by: { listedModules[$0].namespace })
            : [:]
        for (namespace, indices) in byNamespace.sorted(by: { $0.key < $1.key })
        where indices.count > 1 {
            // One entry per distinct instance, in listing order. Two entries of
            // the same type whose fingerprints are both empty cannot be told
            // apart at all, so they fold together and are flagged as such.
            var instances: [(type: String, fingerprint: Set<ObjectIdentifier>, listings: [Int])] = []
            for index in indices {
                let owner = "\(type(of: listedModules[index]))"
                let fingerprint = listedFingerprints[index]
                if let existing = instances.firstIndex(where: {
                    $0.type == owner && $0.fingerprint == fingerprint
                }) {
                    instances[existing].listings.append(index)
                } else {
                    instances.append((owner, fingerprint, [index]))
                }
            }
            for instance in instances where instance.listings.count > 1 {
                // Folded entries with no fingerprint were folded on the type
                // name alone, which is the one case identity cannot settle.
                diagnostics.append(
                    instance.fingerprint.isEmpty
                        ? Self.undecidableListing(
                            instance.type, namespace, instance.listings.count)
                        : Self.duplicateListing(instance.type, instance.listings.count))
                // Registering the same instance twice would go on to report a
                // collision for every entity it declares and a repeat of every
                // placement it makes — all of them describing the one mistake
                // named above. Drop the repeats and let the rest of the
                // bootstrap see the bundle once.
                duplicatedListings.formUnion(instance.listings.dropFirst())
            }
            // Two or more genuinely distinct bundles under one namespace: every
            // property name any two have in common mints one `EntityID` and the
            // later declaration loses. The per-entity collisions below do catch
            // that, but they name the namespace on both sides ("declared by
            // both Attic and Attic"), say nothing about the cure, and repeat
            // once per shadowed room. Say it once, up front, with both
            // declaring types and the fix — hence ahead of Phase 1, so it lands
            // in `diagnostics` before the lines it explains.
            if instances.count > 1 {
                diagnostics.append(Self.sharedNamespace(namespace, instances.map(\.type)))
            }
        }

        // What the rest of the bootstrap registers: the listing with each
        // folded group's repeats removed — a proven repeat of one instance, or,
        // where nothing was declared to tell instances apart, the entries the
        // undecidable line just reported.
        let modules =
            duplicatedListings.isEmpty
            ? listedModules
            : listedModules.indices.filter { !duplicatedListings.contains($0) }
                .map { listedModules[$0] }

        // A bundle that is stored but never registered contributes nothing, and
        // the author's first symptom is a region that is not there. The two
        // ways to arrive at that want different cures; ``unlistedBundle`` and
        // ``freshInstanceBundle`` say which is which. The walk descends because
        // registering a holder does not register what it holds.
        //
        // A `GameContent` is almost always a struct, which cannot hold itself,
        // but the protocol requires only `Sendable` — so a bundle may be a
        // class, and a class can hold itself or close a longer loop. Each class
        // instance is descended into once; the second sighting is still named
        // at its own path and is not walked again.
        var descended: Set<ObjectIdentifier> = []
        func checkStoredBundles(
            _ children: [Mirror.Child], at path: String?, heldBy holder: String?
        ) {
            for child in children {
                guard let label = child.label, let bundle = child.value as? any GameContent
                else { continue }
                let bundlePath = path.map { "\($0).\(label)" } ?? label
                let owner = "\(type(of: bundle))"
                let fingerprint = Self.declarationTokens(of: bundle)
                // A bundle that declares no entity has no fingerprint to match,
                // so its namespace is all there is to go on — which is what
                // decides whether its rules, verbs and timers were registered.
                let isRegistered =
                    fingerprint.isEmpty
                    ? listedNamespaces.contains(bundle.namespace)
                    : registeredFingerprints.contains(fingerprint)
                if !isRegistered {
                    diagnostics.append(
                        listedNamespaces.contains(bundle.namespace)
                            ? Self.freshInstanceBundle(bundlePath, owner, heldBy: holder)
                            : Self.unlistedBundle(bundlePath, owner, heldBy: holder))
                }
                let reflection = Mirror(reflecting: bundle)
                if reflection.displayStyle == .class,
                    !descended.insert(ObjectIdentifier(bundle as AnyObject)).inserted
                {
                    continue
                }
                checkStoredBundles(
                    Array(reflection.children), at: bundlePath, heldBy: owner)
            }
        }
        // Reflected once and shared: the plugin walk below reads the same list.
        let gameChildren = Array(Mirror(reflecting: game).children)
        checkStoredBundles(gameChildren, at: nil, heldBy: nil)

        // A logic-only plugin is stored so the host can splice its factories,
        // but its declarations have no namespace and are never registered.
        // Catch them in the same host-property walk that discovers plugins for
        // status fields, before their first live read can trap mid-turn.
        var plugins: [(property: String, plugin: any GamePlugin)] = []
        func collectPlugins(from children: [Mirror.Child], prefix: String?) {
            for child in children {
                guard let label = child.label, let plugin = child.value as? any GamePlugin,
                    !(child.value is any GameContent)
                else { continue }
                let property = prefix.map { "\($0).\(label)" } ?? label
                plugins.append((property, plugin))
            }
        }
        collectPlugins(from: gameChildren, prefix: nil)
        for module in modules {
            collectPlugins(
                from: Array(Mirror(reflecting: module).children), prefix: module.namespace)
        }
        for (property, plugin) in plugins {
            let owner = "\(type(of: plugin))"
            let pluginDeclarations = Mirror(reflecting: plugin).children.compactMap {
                pluginChild -> (name: String, value: Any)? in
                guard var declaration = pluginChild.label else { return nil }
                if declaration.hasPrefix("_") { declaration.removeFirst() }
                return (declaration, pluginChild.value)
            }.sorted(by: { $0.name < $1.name })
            for (declaration, value) in pluginDeclarations {
                let kind: (type: String, plural: String)?
                switch value {
                case is AnyGlobal: kind = ("@Global", "global state")
                case is Location: kind = ("Location", "locations")
                case is Item: kind = ("Item", "items")
                case is Actor: kind = ("Actor", "actors")
                default: kind = nil
                }
                if let kind {
                    diagnostics.append(
                        "plugin \"\(property)\" (\(owner)) stores \(kind.type) "
                            + "\"\(declaration)\"; a GamePlugin cannot declare \(kind.plural). "
                            + "Use a GameContent bundle instead.")
                }
            }
        }

        // Phase 1 — discover stored declarations by reflection, over the game
        // itself and each of its content bundles. The property name is the
        // entity's ID; a name claimed by two declarations is a fatal collision.
        // A bundle passes its `namespace`, which prefixes its entity IDs so a
        // reusable bundle can't collide with the host; the game passes `nil` and
        // keeps bare IDs.
        func register(_ subject: Any, namespace: String?) {
            // Named for the *type* that declared it, not the namespace. A
            // namespace is the one thing two owners can share, so naming it
            // here produced "declared by both Attic and Attic" — a string
            // identifying neither declaration. A type name is grep-able in
            // source, which is where the author has to go.
            let owner = "\(type(of: subject))"

            // Claims `id` for this owner, or records a collision and returns
            // false if another declaration already took it. The bare `player`
            // ID is reserved for the player's own placements (`Placement.heldBy`),
            // so a host declaration (never namespaced) can't claim it.
            func claim(_ id: EntityID) -> Bool {
                if id == .player {
                    diagnostics.append(Self.reservedPlayerID(owner))
                    return false
                }
                if let prior = declaredBy[id] {
                    diagnostics.append(Self.collision(id, prior, owner))
                    return false
                }
                declaredBy[id] = owner
                return true
            }

            for child in Mirror(reflecting: subject).children {
                guard var label = child.label else { continue }
                if child.value is AnyGlobal, label.hasPrefix("_") {
                    label.removeFirst()  // property wrappers (@Global, @Latch)
                }
                let id = namespace.map { EntityID("\($0).\(label)") } ?? EntityID(label)

                switch child.value {
                case let location as Location:
                    guard claim(id) else { continue }
                    if let existing = registry.id(for: location.token) {
                        diagnostics.append(
                            "\"\(id)\" and \"\(existing)\" are the same Location value; "
                                + "each location must be its own declaration.")
                        continue
                    }
                    registry.ids[ObjectIdentifier(location.token)] = id
                    registry.locations[id] = location
                    locations[id] = LocationDefinition(traits: location.traits) {
                        duplicateDeclarations[id, default: []].append($0)
                    }

                case let item as Item:
                    guard claim(id) else { continue }
                    if let existing = registry.id(for: item.token) {
                        diagnostics.append(
                            "\"\(id)\" and \"\(existing)\" are the same Item value; "
                                + "each item must be its own declaration.")
                        continue
                    }
                    registry.ids[ObjectIdentifier(item.token)] = id
                    registry.items[id] = item
                    items[id] = ItemDefinition(traits: item.traits) {
                        duplicateDeclarations[id, default: []].append($0)
                    }

                case let actor as Actor:
                    guard claim(id) else { continue }
                    if let existing = registry.id(for: actor.token) {
                        diagnostics.append(
                            "\"\(id)\" and \"\(existing)\" are the same Actor value; "
                                + "each actor must be its own declaration.")
                        continue
                    }
                    // Actors live in the item registry — one storage path
                    // for placement, visibility, rules, and saves. The
                    // definition's flag is what makes them people.
                    registry.ids[ObjectIdentifier(actor.token)] = id
                    registry.items[id] = actor.asItem
                    var definition = ItemDefinition(traits: actor.traits) {
                        duplicateDeclarations[id, default: []].append($0)
                    }
                    definition.isActor = true
                    items[id] = definition

                case let global as AnyGlobal:
                    guard claim(id) else { continue }
                    if let existing = registry.id(for: global.token) {
                        diagnostics.append(
                            "\"\(id)\" and \"\(existing)\" are the same @Global value; "
                                + "each global must be its own declaration.")
                        continue
                    }
                    registry.ids[ObjectIdentifier(global.token)] = id
                    globals[id] = GlobalDefinition(
                        defaultValue: global.defaultStateValue.validated(forGlobal: id),
                        accepts: global.accepts)

                default:
                    continue
                }
            }
        }

        register(game, namespace: nil)
        for module in modules {
            register(module, namespace: module.namespace)
        }

        // The player is a thing in the world too, so `X ME` has something to
        // answer with. Synthesized rather than declared — every game has
        // exactly one player and no game should have to write it down — but
        // stored exactly like any other item, so vocabulary, scope, rules and
        // saves need no second code path. It bypasses `claim`, which exists to
        // stop an *author* taking this ID.
        registry.ids[ObjectIdentifier(Player.itemToken)] = .player
        registry.items[.player] = Player().item
        var playerItem = ItemDefinition(traits: Player.itemTraits)
        playerItem.isActor = true
        // "yourself" takes no article. The self lines cover the sites that
        // matter, but a line reached with the player in the object slot should
        // say "You can't reach yourself.", never "the yourself".
        playerItem.isProperName = true
        items[.player] = playerItem

        // Custom verb rows are validated up front: a malformed pattern is a
        // wiring error, reported alongside every other fatal diagnostic. The
        // rows themselves are merged into the table in phase 3 below.
        let customVerbs = modules.flatMap { $0.verbs } + game.verbs
        for rule in customVerbs {
            diagnostics.append(contentsOf: rule.patternProblems)
        }

        func diagnoseBlank(_ text: String?, on subject: String, as field: String) {
            guard let blank = text?.blankTextDiagnostic else { return }
            diagnostics.append("\(subject) declares \(blank) \(field).")
        }

        for (id, definition) in locations.sorted(by: { $0.key < $1.key }) {
            for declaration in duplicateDeclarations[id, default: []] {
                diagnostics.append("location \"\(id)\" declares \(declaration) more than once.")
            }
            if definition.name == nil {
                diagnostics.append("location \"\(id)\" has no name(…) trait.")
            }
            diagnoseBlank(definition.name, on: "location \"\(id)\"", as: "name(…) trait")
            diagnoseBlank(
                definition.description, on: "location \"\(id)\"", as: "description(…) trait")
            diagnoseBlank(
                definition.mapRegion, on: "location \"\(id)\"", as: "mapRegion(…) trait")
        }
        for (id, definition) in items.sorted(by: { $0.key < $1.key }) {
            let kind = definition.isActor ? "actor" : "item"
            for declaration in duplicateDeclarations[id, default: []] {
                diagnostics.append("\(kind) \"\(id)\" declares \(declaration) more than once.")
            }
            if definition.name == nil {
                diagnostics.append("\(kind) \"\(id)\" has no name(…) trait.")
            }
            let subject = "\(kind) \"\(id)\""
            diagnoseBlank(definition.description, on: subject, as: "description(…) trait")
            diagnoseBlank(definition.firstSight, on: subject, as: "firstSight(…) trait")
            diagnoseBlank(definition.article, on: subject, as: "article(…) trait")
            if let pair = definition.twoStateDescription {
                diagnoseBlank(
                    pair.text, on: subject, as: "description(when:_:otherwise:) text")
                diagnoseBlank(
                    pair.otherwise, on: subject,
                    as: "description(when:_:otherwise:) otherwise text")
            }
            if let pair = definition.twoStateFirstSight {
                diagnoseBlank(
                    pair.text, on: subject, as: "firstSight(when:_:otherwise:) text")
                diagnoseBlank(
                    pair.otherwise, on: subject,
                    as: "firstSight(when:_:otherwise:) otherwise text")
            }
            // A negative cap has no reading. Zero is a real declaration — a
            // holder that takes nothing — and an omitted one means unlimited,
            // so there is nothing below zero left for an author to have meant.
            // Fatal rather than warned, because every other value in the range
            // says something.
            func diagnoseNegative(_ value: Int?, as trait: String) {
                guard let value, value < 0 else { return }
                diagnostics.append(
                    "\(subject) declares \(trait)(\(value)); a capacity cannot be negative. "
                        + "Use 0 to permit nothing, or omit the trait for no limit.")
            }
            diagnoseNegative(definition.capacity, as: "capacity")
            diagnoseNegative(definition.surfaceCapacity, as: "surfaceCapacity")
        }
        // Phase 2 — evaluate the map block.
        var exits: [EntityID: [Direction: ExitTarget]] = [:]
        var secretExits: [EntityID: Set<Direction>] = [:]
        var placements: [EntityID: Placement] = [:]
        var placementClaims: [EntityID: String] = [:]
        var wornItems: Set<EntityID> = []
        var playerStart: EntityID?

        func resolveLocation(_ token: RefToken, role: String) -> EntityID? {
            guard let id = registry.id(for: token), registry.locations[id] != nil else {
                diagnostics.append(
                    Self.unregistered("\(role) references a location"))
                return nil
            }
            return id
        }

        func resolveItem(_ token: RefToken, role: String) -> EntityID? {
            guard let id = registry.id(for: token), registry.items[id] != nil else {
                diagnostics.append(
                    Self.unregistered("\(role) references an item"))
                return nil
            }
            return id
        }

        /// Files a resolved exit under its direction, complaining first if that
        /// direction has already been claimed. Every exit kind ends here, so a
        /// sixth one cannot forget the check or word it differently.
        func claimExit(
            _ target: ExitTarget, _ direction: Direction, from fromID: EntityID, secret: Bool
        ) {
            if exits[fromID]?[direction] != nil {
                diagnostics.append(
                    "\"\(fromID)\" declares its \(direction) exit more than once.")
            }
            exits[fromID, default: [:]][direction] = target
            guard secret else { return }
            if case .blocked = target {
                diagnostics.append(
                    "\"\(fromID)\"'s \(direction) exit is blocked and declared .secret; "
                        + "a blocked exit is never walked, so it would never be drawn.")
            } else {
                secretExits[fromID, default: []].insert(direction)
            }
        }

        /// Files an item's initial position once. The rendered claim keeps the
        /// author-facing spelling (`worn` versus `held`, for example), which a
        /// `Placement` alone cannot reconstruct after both lower to `.heldBy`.
        /// Every map form ends here so a new form cannot accidentally restore
        /// the old, silent last-wins behavior.
        func claimPlacement(_ placement: Placement, for itemID: EntityID, as claim: String) {
            if let firstClaim = placementClaims[itemID] {
                diagnostics.append(
                    "\"\(itemID)\" declares its placement more than once: first \(firstClaim), "
                        + "then \(claim).")
            } else {
                placementClaims[itemID] = claim
            }
            placements[itemID] = placement
        }

        /// What a map entry that is not an exit declares, in a diagnostic's words, or `nil` for an exit. Resolves quietly: an unregistered item is reported by the case that resolves it, not here as well.
        func nonExitSubject(of entry: MapEntry) -> String? {
            switch entry.kind {
            case .exit, .blockedExit, .doorExit, .conditionalExit, .dynamicExit:
                return nil
            case .placement(let item, _):
                return "the placement of \"\(registry.id(for: item)?.raw ?? "an item")\""
            case .playerStart:
                return "player.starts(in:)"
            case .lockKey(let item, _):
                return "the lockedBy entry for \"\(registry.id(for: item)?.raw ?? "an item")\""
            }
        }

        let mapEntries: [(namespace: String?, entry: MapEntry)] =
            game.map.entries.map { (nil, $0) }
            + modules.flatMap { module in module.map.entries.map { (module.namespace, $0) } }
        for (ownerNamespace, entry) in mapEntries {
            if entry.isSecret, let subject = nonExitSubject(of: entry) {
                diagnostics.append("\(subject) is declared .secret; only an exit can be secret.")
            }
            switch entry.kind {
            case .exit(let from, let direction, let to):
                guard let fromID = resolveLocation(from, role: "the source of a \(direction) exit"),
                    let toID = resolveLocation(
                        to, role: "the \(direction) exit from \"\(fromID)\"")
                else { continue }
                claimExit(.to(toID), direction, from: fromID, secret: entry.isSecret)

            case .blockedExit(let from, let direction, let message):
                guard
                    let fromID = resolveLocation(
                        from, role: "the source of a blocked \(direction) exit")
                else {
                    continue
                }
                diagnoseBlank(
                    message, on: "location \"\(fromID)\"",
                    as: "blocked \(direction) exit message")
                claimExit(.blocked(message), direction, from: fromID, secret: entry.isSecret)

            case .doorExit(let from, let direction, let to, let doorToken):
                guard
                    let fromID = resolveLocation(
                        from, role: "the source of a \(direction) door exit"),
                    let toID = resolveLocation(
                        to, role: "the \(direction) exit from \"\(fromID)\"")
                else { continue }
                guard
                    let doorID = resolveItem(
                        doorToken, role: "the \(direction) door from \"\(fromID)\"")
                else {
                    continue
                }
                // A door must be openable — otherwise `go` has no open state to
                // gate on and the closed/open refusal is meaningless.
                if items[doorID]?.isOpenable != true {
                    diagnostics.append(
                        "\"\(fromID)\"'s \(direction) exit uses \"\(doorID)\" as a door, "
                            + "which is not declared openable.")
                }
                items[doorID]?.isDoor = true
                claimExit(.door(to: toID, door: doorID), direction, from: fromID, secret: entry.isSecret)

            case .conditionalExit(let from, let direction, let to, let condition, let blocked):
                guard
                    let fromID = resolveLocation(
                        from, role: "the source of a conditional \(direction) exit")
                else { continue }
                diagnoseBlank(
                    blocked, on: "location \"\(fromID)\"",
                    as: "conditional \(direction) exit otherwise message")
                guard
                    let toID = resolveLocation(
                        to, role: "the \(direction) exit from \"\(fromID)\"")
                else { continue }
                let ownedCondition: @Sendable () -> Bool =
                    if let ownerNamespace {
                        { Ctx.owned(ownerNamespace, condition) }
                    } else {
                        condition
                    }
                claimExit(
                    .conditional(to: toID, condition: ownedCondition, blocked: blocked),
                    direction, from: fromID, secret: entry.isSecret)

            case .dynamicExit(let from, let direction, let mapsTo, let destination):
                guard
                    let fromID = resolveLocation(
                        from, role: "the source of a dynamic \(direction) exit")
                else { continue }
                // The destination is a closure, so there is nothing to resolve
                // here and nothing to add to `reachableRooms` — see
                // `Location.exit(_:mapsTo:toward:)` for what that costs. The
                // bootstrap still checks the direction's claim, and resolves the
                // map destination, which is a plain room reference like any
                // other exit's; only `DeclaredMap` reads it.
                // The closure's result is checked when it runs, and the
                // wrapper is what makes that message findable: `fromID` and
                // `direction` are in scope here and nowhere downstream — see
                // `TurnFrame.dynamicDestination(_:from:toward:)`.
                let mapsToID = mapsTo.flatMap {
                    resolveLocation($0, role: "the map destination of \"\(fromID)\"'s \(direction) exit")
                }
                let ownedDestination: @Sendable () -> Location =
                    if let ownerNamespace {
                        { Ctx.owned(ownerNamespace, destination) }
                    } else {
                        destination
                    }
                claimExit(
                    .dynamic(
                        destination: {
                            Ctx.current.dynamicDestination(
                                ownedDestination(), from: fromID, toward: direction)
                        },
                        mapsTo: mapsToID),
                    direction, from: fromID, secret: entry.isSecret)

            case .placement(let itemToken, let target):
                guard let itemID = resolveItem(itemToken, role: "a placement") else {
                    continue
                }
                switch target {
                case .location(let token):
                    guard
                        let locationID = resolveLocation(
                            token, role: "the placement of \"\(itemID)\"")
                    else { continue }
                    claimPlacement(.room(locationID), for: itemID, as: "in \"\(locationID)\"")
                case .on(let token):
                    guard
                        let surfaceID = resolveItem(
                            token, role: "the placement of \"\(itemID)\"")
                    else { continue }
                    if items[surfaceID]?.isSurface != true {
                        diagnostics.append(
                            "\"\(itemID)\" is placed on \"\(surfaceID)\", which is "
                                + "not declared as a surface.")
                    }
                    claimPlacement(.on(surfaceID), for: itemID, as: "on \"\(surfaceID)\"")
                case .inside(let token):
                    guard
                        let containerID = resolveItem(
                            token, role: "the placement of \"\(itemID)\"")
                    else { continue }
                    if items[containerID]?.isContainer != true {
                        diagnostics.append(
                            "\"\(itemID)\" is placed inside \"\(containerID)\", which is "
                                + "not declared as a container.")
                    }
                    claimPlacement(.inside(containerID), for: itemID, as: "inside \"\(containerID)\"")
                case .worn:
                    claimPlacement(.heldBy(.player), for: itemID, as: "worn by the player")
                    wornItems.insert(itemID)
                case .held:
                    claimPlacement(.heldBy(.player), for: itemID, as: "held by the player")
                case .heldBy(let token):
                    guard
                        let holderID = resolveItem(
                            token, role: "the placement of \"\(itemID)\"")
                    else { continue }
                    // `starts(heldBy:)` only accepts an Actor, so this is
                    // defensive symmetry with the surface/container checks
                    // above, not a reachable authoring mistake.
                    if items[holderID]?.isActor != true {
                        diagnostics.append(
                            "\"\(itemID)\" starts heldBy \"\(holderID)\", which is "
                                + "not an Actor.")
                    }
                    claimPlacement(.heldBy(holderID), for: itemID, as: "held by \"\(holderID)\"")
                }

            case .playerStart(let token):
                if playerStart != nil {
                    diagnostics.append("the map block declares player.starts(in:) more than once.")
                }
                playerStart = resolveLocation(token, role: "player.starts(in:)")

            case .lockKey(let itemToken, let keyToken):
                guard let itemID = resolveItem(itemToken, role: "a lockedBy entry"),
                    let keyID = resolveItem(keyToken, role: "the lock key for an item")
                else { continue }
                if items[itemID]?.isLockable == true {
                    diagnostics.append(
                        "\"\(itemID)\" declares lockedBy more than once.")
                }
                // The entry itself confers lockability — there is no separate
                // trait. The item starts locked unless `startsUnlocked` (seeded
                // below alongside the other opening state).
                items[itemID]?.isLockable = true
                items[itemID]?.lockKey = keyID
            }
        }

        // Two items can be placed inside each other. Both placements resolve —
        // each holder passes the surface/container check above, which is all
        // that branch looks at — and nothing asks where the *holder* sits. So
        // the game boots with neither item in any room: neither can be listed,
        // reached, taken or seen, and nothing anywhere says so.
        //
        // Fatal, like every neighbouring placement mistake, and for a stronger
        // reason than any of them: a cycle is unreachable by construction, and
        // no rule can undo a placement that was never valid.

        /// The loop that `id`'s placement chain closes, as `(thing, how it sits
        /// in the next one)` pairs — or `nil` when the chain roots, which every
        /// legal placement does. `.nowhere` is not seeded until below, so an
        /// item that declares no placement at all reads `nil` here and roots
        /// the same way.
        ///
        /// Rotated onto the loop's lowest ID, so one tangle is one value
        /// however the walk came to it. Every member finds the same loop, and
        /// so does everything hanging off one, and that is what lets the caller
        /// report it once.
        var verifiedAcyclic: Set<EntityID> = []
        func placementLoop(from id: EntityID) -> [(id: EntityID, link: HolderLink)]? {
            var chain: [(id: EntityID, link: HolderLink)] = []
            var seen: Set<EntityID> = []
            var current = id
            while !verifiedAcyclic.contains(current) {
                if !seen.insert(current).inserted,
                    let start = chain.firstIndex(where: { $0.id == current })
                {
                    let loop = chain[start...]
                    guard let anchor = loop.indices.min(by: { loop[$0].id < loop[$1].id })
                    else { return nil }
                    return Array(loop[anchor...] + loop[..<anchor])
                }
                let link: HolderLink
                switch placements[current] {
                case .on(let holder): link = ("on", holder)
                case .inside(let holder): link = ("inside", holder)
                // Unreachable today — `starts(heldBy:)` takes an Actor, and an
                // Actor can only start in a room — but `Placement.heldBy`
                // reserves itself for NPC inventories, and walking it is free.
                case .heldBy(let holder): link = ("held by", holder)
                case .room, .nowhere, nil:
                    verifiedAcyclic.formUnion(seen)
                    return nil
                }
                chain.append((current, link))
                current = link.holder
            }
            verifiedAcyclic.formUnion(seen)
            return nil
        }

        var loopsReported: Set<EntityID> = []
        for id in placements.keys.sorted() where !verifiedAcyclic.contains(id) {
            guard let loop = placementLoop(from: id),
                let anchor = loop.first,
                loopsReported.insert(anchor.id).inserted
            else { continue }
            diagnostics.append(Self.placementCycle(loop))
        }

        if playerStart == nil {
            diagnostics.append("the map block never declares player.starts(in:).")
        }

        guard diagnostics.isEmpty, let playerStart else {
            throw BootstrapError(diagnostics: diagnostics)
        }

        for id in items.keys.sorted() where placements[id] == nil {
            placements[id] = .nowhere
        }

        var state = WorldState(playerLocation: playerStart, placements: placements)
        state.wornItems = wornItems
        state.litRooms = Set(locations.filter(\.value.inherentlyLit).keys)
        // Openable containers start open only with `startsOpen`; lockable items
        // start locked unless `startsUnlocked`. Non-openable containers are
        // implicitly open and never tracked in `openItems`.
        state.openItems = Set(
            items.filter { $0.value.isOpenable && $0.value.startsOpen }.keys)
        state.lockedItems = Set(
            items.filter { $0.value.isLockable && !$0.value.startsUnlocked }.keys)
        // Light sources start lit only with `startsLit`; the flag on a
        // non-light-source is inert and gets a warning below.
        state.litItems = Set(
            items.filter { $0.value.isLightSource && $0.value.startsLit }.keys)

        // Phase 3 — assemble the verb table and vocabulary. Built-ins first,
        // then bundle verbs, then the host game's — so precedence runs
        // built-ins < bundles/plugins < host game, and with last-wins the host
        // beats a bundle that claims the same shape. A custom row whose verb
        // and shape match a built-in reclaims it (last-wins) with a non-fatal
        // warning, so an author can override a verb while keeping it visible.
        // Keyed off `coreTable`, not `standardTable`: reclaiming a *stub* row
        // shadows no behavior, and overriding one is the expected end state, so
        // that case is silent. The intent has to match too, not just the shape:
        // a `verbs` block that lists an engine intent splices rows identical to
        // the built-in ones, and a row that reclaims a shape for the intent
        // that already held it overrides nothing.
        var verbWarnings: [String] = []
        let coreIntentsByShape = Dictionary(
            uniqueKeysWithValues: SyntaxRule.coreTable.map { ($0.key, $0.intent) })
        for verb in customVerbs {
            // A direction is not a row in any verb table, so the override check
            // further down this loop cannot see this collision. `StandardParser.parse` answers a
            // line holding one token that names a direction with `.go` before
            // it assembles any candidate rows at all, so a pattern that is
            // exactly one direction word is unreachable. Only that shape:
            // `["north", .directObject]` still matches `north sword`, because a
            // two-token line never takes the shortcut.
            if verb.elements.count == 1, let word = verb.literalWords.first,
                Vocabulary.standardDirections[word] != nil
            {
                verbWarnings.append(
                    "custom verb \"\(verb.patternDescription)\" can never match: the parser "
                        + "reads a line holding nothing but \"\(word)\" as the direction, "
                        + "before any verb row is considered.")
            }
            guard let claimed = coreIntentsByShape[verb.key], claimed != verb.intent else { continue }
            verbWarnings.append(
                "custom verb \"\(verb.patternDescription)\" overrides a "
                    + "built-in verb of the same shape.")
        }
        verbWarnings.append(contentsOf: Self.abbreviatedPromptWarnings(customVerbs))
        let syntaxRules = Self.dedupedLastWins(SyntaxRule.standardTable + customVerbs)
        verbWarnings.append(contentsOf: Self.respellingWarnings(syntaxRules))
        var vocabulary = Vocabulary()
        vocabulary.directions = Vocabulary.standardDirections
        // Every declared word — an item's, a verb pattern's, a game's filler
        // list — goes through `Vocabulary.words(in:)`, the same split the
        // tokenizer applies to what the player types. Registering a declaration
        // verbatim instead is what made `adjectives("master's")` a string no
        // token could equal: dead on arrival, and silent both ways.
        var wordDiagnostics: [String] = []
        /// Splits a declared phrase, or reports it if there is no word in it.
        func declaredWords(_ phrase: String, _ role: String, _ id: EntityID) -> [String] {
            let words = Vocabulary.words(in: phrase)
            if words.isEmpty {
                wordDiagnostics.append(
                    "\"\(id)\" declares the \(role) \"\(phrase)\", which has no letters "
                        + "or digits in it; there is no word there for the parser to match.")
            }
            return words
        }
        for rule in syntaxRules {
            // Leading words identify the verb; literals deeper in the pattern
            // (particles, prepositions) are structural words the parser must
            // still recognize as known.
            vocabulary.verbWords.formUnion(rule.leadingWords)
            vocabulary.prepositions.formUnion(
                rule.literalWords.dropFirst(rule.leadingWords.count))
            // A literal answers to its synonyms wherever in the pattern it
            // stands, so those count as structural too: a word the parser will
            // match is a word it admits to knowing, and a noise word that would
            // make `into` untypeable is caught by the same diagnostic as one
            // aimed at the `in` the row was written with. Not verb words,
            // though — Tab-completion offers `look`, never `look into`.
            for word in rule.literalWords {
                vocabulary.prepositions.formUnion(
                    Vocabulary.spellings(of: word).subtracting([word]))
            }
            // A pattern's literals are declarations too, and die the same way.
            for word in rule.literalWords
            where Vocabulary.words(in: word) != [word] {
                wordDiagnostics.append(
                    "the verb pattern \"\(rule.patternDescription)\" declares the word "
                        + "\"\(word)\", which must be a single lowercase alphanumeric token "
                        + "the parser can match.")
            }
        }
        let sortedItems = items.sorted(by: { $0.key < $1.key })
        var vocabularyWarnings: [String] = []
        for (id, item) in sortedItems {
            var lexicon = ItemLexicon()
            // A name and a synonym are both noun phrases: the last word is the
            // noun, the words in front of it are adjectives.
            let nameWords = item.name.map { declaredWords($0, "name", id) } ?? []
            if let noun = nameWords.last {
                lexicon.nouns.insert(noun)
            }
            lexicon.adjectives.formUnion(nameWords.dropLast())
            for phrase in item.adjectives {
                lexicon.adjectives.formUnion(declaredWords(phrase, "adjective", id))
            }
            for phrase in item.synonyms {
                let words = declaredWords(phrase, "synonym", id)
                guard let noun = words.last else { continue }
                lexicon.nouns.insert(noun)
                lexicon.adjectives.formUnion(words.dropLast())
            }
            // Pronouns and multi-object keywords resolve before any lexicon,
            // so a word claimed here would never reach this item.
            for word in lexicon.nouns.union(lexicon.adjectives).sorted()
            where Vocabulary.reservedWords.contains(word) {
                vocabularyWarnings.append(
                    "item \"\(id)\" answers to \"\(word)\", a reserved parser word "
                        + "(pronoun or multi-object keyword); the parser will never "
                        + "match it to this item.")
            }
            vocabulary.itemLexicons[id] = lexicon
            vocabulary.displayNames[id] = item.name ?? id.raw
            if item.isProperName { vocabulary.properNames.insert(id) }
            if item.isPlural { vocabulary.plurals.insert(id) }
        }

        // Game- and bundle-declared filler words join the built-in articles.
        // Noise words are stripped at tokenize time, before any matching, so
        // one that doubles as a verb, preposition, direction, or item word
        // would make that word untypeable — a fatal authoring error. The
        // built-in articles are checked alongside the game's own: a declaration
        // that lands on one of those is just as untypeable, and nothing was
        // looking.
        //
        // The words the parser claims for itself are checked the same way, and
        // for the same reason: stripping happens ahead of *every* reading of a
        // line, so a game declaring `it`, `all`, `and`, `but` or `his` as
        // filler silently loses each of those words: a pronoun, a multi-object
        // keyword, the conjunction, an exception keyword, and a possessive the
        // parser drops in front of a noun. Reserved words are tested before
        // possessives, so `her` — which is in both sets — reports as the
        // pronoun, the costlier of the two.
        var itemWords: Set<String> = []
        for lexicon in vocabulary.itemLexicons.values {
            itemWords.formUnion(lexicon.nouns)
            itemWords.formUnion(lexicon.adjectives)
        }
        let customNoise = (modules.flatMap(\.noiseWords) + game.noiseWords)
            .flatMap(Vocabulary.words(in:))
        for word in customNoise + Vocabulary.defaultNoiseWords.sorted() {
            let clash: String? =
                if vocabulary.verbWords.contains(word) {
                    "a verb word"
                } else if vocabulary.prepositions.contains(word) {
                    "a structural word in a verb pattern"
                } else if vocabulary.directions.keys.contains(word) {
                    "a direction"
                } else if Vocabulary.reservedWords.contains(word) {
                    "a reserved parser word (a pronoun or a multi-object keyword)"
                } else if Vocabulary.conjunctions.contains(word) {
                    "a word that joins two object phrases"
                } else if Vocabulary.exclusions.contains(word) {
                    "a word that excepts objects from a group"
                } else if Vocabulary.possessives.contains(word) {
                    "a possessive the parser drops in front of a noun"
                } else if itemWords.contains(word) {
                    "an item word"
                } else {
                    nil
                }
            if let clash {
                wordDiagnostics.append(
                    "noise word \"\(word)\" is also \(clash); stripping it "
                        + "would make that word untypeable.")
            }
        }
        guard wordDiagnostics.isEmpty else {
            throw BootstrapError(diagnostics: wordDiagnostics)
        }
        vocabulary.noiseWords.formUnion(customNoise)
        vocabulary.finalize()

        var traitWarnings: [String] = []
        for (id, item) in sortedItems {
            if item.startsLit && !item.isLightSource {
                traitWarnings.append(
                    "item \"\(id)\" declares startsLit but is not a lightSource; "
                        + "the flag has no effect.")
            }
            if item.startsUnlocked && !item.isLockable {
                traitWarnings.append(
                    "item \"\(id)\" declares startsUnlocked but has no lockedBy entry; "
                        + "the flag has no effect.")
            }
            if item.startsOpen && !item.isOpenable {
                traitWarnings.append(
                    "item \"\(id)\" declares startsOpen but is not openable; "
                        + "the flag has no effect.")
            }
            if item.capacity != nil && !item.isContainer {
                traitWarnings.append(
                    "item \"\(id)\" declares capacity but is not a container; "
                        + "the trait has no effect.")
            }
            if item.surfaceCapacity != nil && !item.isSurface {
                traitWarnings.append(
                    "item \"\(id)\" declares surfaceCapacity but is not a surface; "
                        + "the trait has no effect.")
            }
            if item.isTransparent && !item.isContainer {
                traitWarnings.append(
                    "item \"\(id)\" declares transparent but is not a container; "
                        + "the trait has no effect.")
            }
            // An article the engine can never print: `properName` suppresses
            // the article outright and `plural` replaces it with "some", so
            // under either of those the declared word is a third opinion
            // nothing asks for. A blank article never reaches this loop: it is
            // a fatal diagnostic above (Gate 1, line ~666), which throws
            // before trait warnings are collected — so `article` here is
            // never blank and needs no re-check.
            if let article = item.article {
                let kind = item.isActor ? "actor" : "item"
                if item.isProperName {
                    traitWarnings.append(
                        "\(kind) \"\(id)\" declares article(\"\(article)\") and properName; "
                            + "a proper name takes no article, so the trait has no effect.")
                } else if item.isPlural {
                    traitWarnings.append(
                        "\(kind) \"\(id)\" declares article(\"\(article)\") and plural; "
                            + "a plural name takes \"some\", so the trait has no effect.")
                }
            }
            if wornItems.contains(id) && !item.isWearable {
                traitWarnings.append(
                    "item \"\(id)\" starts worn but is not wearable; the placement creates "
                        + "an item the player cannot remove or wear again.")
            }
        }
        // A two-state text with a branch that can never print: `isOpen` on
        // anything not `openable` is a constant, and so are `isLit` without
        // `lightSource`, `isLocked` without a lock and `isWorn` without
        // `wearable`; nothing is described before it is revealed; and the
        // listing channel has gates of its own. The rows are the table in
        // `TwoStateText`. The closure form is wrong in silence here; the trait
        // form can say so.
        for (id, item) in sortedItems {
            for (pair, channel) in item.twoStateTexts {
                guard let why = pair.deadBranch(on: item, channel: channel) else { continue }
                traitWarnings.append(
                    "item \"\(id)\" declares \(channel.traitName)(when: \(pair.conditionName), …) "
                        + "but \(why), so one of its two texts never prints.")
            }
        }
        // Obeying is something a *person* does. On anything else the trait has
        // nobody to describe: the parser only ever addresses an actor.
        for (id, item) in sortedItems
        where item.takesOrders && !item.isActor {
            traitWarnings.append(
                "item \"\(id)\" declares takesOrders but is not an actor; only a "
                    + "person can be given an order, and the flag has no effect.")
        }
        // The two description channels are two. `firstSight` is spent on the
        // room listing and only until the item is touched; `description` answers
        // EXAMINE forever. One string in both makes EXAMINE assert a floor
        // position — "The deceased adventurer's useless lantern is here." — for
        // a thing the player is holding, and the transcript reads fine right up
        // until they pick it up.
        //
        // Actors are exempt, and not as a courtesy: an actor's listing line is
        // a *standing* presence line, reprinted on every look rather than spent
        // on first touch, so the same sentence is as true of the examine channel
        // as of the listing one. ZIL says so too — `TROLL-FCN` answers EXAMINE
        // with `<GETP ,TROLL ,P?LDESC>` on purpose. (#350)
        //
        // A two-state text is two sentences on its channel, and the check is
        // about the words: one of them shared across the channels is the same
        // defect in a different spelling.
        for (id, item) in sortedItems
        where !item.isActor && !Set(item.firstSightTexts).isDisjoint(with: item.descriptionTexts) {
            traitWarnings.append(
                "item \"\(id)\" gives one sentence to firstSight(…) and description(…); "
                    + "the room listing is spent on first touch and EXAMINE is not, so "
                    + "examining it while it is held will assert where it is lying.")
        }
        // A capitalized name is very nearly a proper name, and the stock lines
        // put an article in front of anything that isn't one — "the Mrs. Vane".
        // Not inferred, because "Elvish sword" is a common noun and so is
        // "Orange Grove Avenue"; warned about, because the author who meant a
        // proper name will otherwise find out from a transcript. Locations are
        // exempt: the engine never articles a room name.
        for (id, item) in sortedItems
        where !item.isProperName && item.name?.first?.isUppercase == true {
            traitWarnings.append(
                "\(item.isActor ? "actor" : "item") \"\(id)\" is named "
                    + "\"\(item.name ?? id.raw)\", which reads as a proper name but is "
                    + "not declared properName; stock lines will say "
                    + "\"the \(item.name ?? id.raw)\".")
        }
        // Mechanical item traits on an actor are legal but almost never
        // intended — an actor holds things via its inventory, not by being a
        // container. Warn, don't strip: the trait behaves item-like if left.
        for (id, item) in sortedItems where item.isActor {
            let mechanical: [(Bool, String)] = [
                (item.isWearable, "declares the item trait \"wearable\""),
                (item.isScenery, "declares the item trait \"scenery\""),
                (item.isSurface, "declares the item trait \"surface\""),
                (item.isContainer, "declares the item trait \"container\""),
                (item.isOpenable, "declares the item trait \"openable\""),
                (item.startsOpen, "declares the item trait \"startsOpen\""),
                (item.isTransparent, "declares the item trait \"transparent\""),
                (item.isLockable, "declares a lockedBy entry"),
                (item.startsUnlocked, "declares the item trait \"startsUnlocked\""),
                (item.capacity != nil, "declares the item trait \"capacity\""),
                (item.surfaceCapacity != nil, "declares the item trait \"surfaceCapacity\""),
            ]
            for (declared, phrase) in mechanical where declared {
                traitWarnings.append(
                    "actor \"\(id)\" \(phrase); actors hold "
                        + "things via their inventory, and it will behave "
                        + "item-like if left in place.")
            }
        }
        // `alwaysListed` is inert on an actor rather than item-like, so it gets
        // its own sentence instead of a row in `mechanical` above. The trait
        // buys an item out of the touch gate on the listing channel, and
        // `RoomDescriber.sayListing(of:stock:)` never puts an actor behind that
        // gate: it counts a person as still news on every look. So the
        // transcript reads the same with the trait and without it.
        for (id, item) in sortedItems where item.isActor && item.isAlwaysListed {
            traitWarnings.append(
                "actor \"\(id)\" declares the item trait \"alwaysListed\"; an actor's "
                    + "listing line is never spent on a first touch, so there is nothing "
                    + "for the trait to keep.")
        }

        // Phase 3b — assemble the stage-4 default-action overrides. Bundle
        // actions are auto-collected like bundle verbs; a plugin's actions
        // reach here only if the host splices them into its own `actions`
        // block. Bundle actions come first, then the host game's — so
        // precedence runs built-ins < bundles/plugins < host game, and a host
        // action for the same intent beats a bundle's (last-wins), matching
        // the verb merge. A row whose intent matches a built-in reclaims it,
        // with the same non-fatal warning policy as verbs.
        let customActions =
            modules.flatMap { module in module.actions.map { $0.owned(by: module.namespace) } }
            + game.actions
        var actionWarnings: [String] = []
        var actionOverrides: [Intent: IntentAction] = [:]
        for action in customActions {
            if DefaultActions.engineIntents.contains(action.intent) {
                // UNDO and its neighbours are answered in `GameWorld.run`,
                // before any stage runs, so this row is dead on arrival. Silence
                // here would read as "registered" and cost somebody an
                // afternoon.
                actionWarnings.append(
                    "custom action for intent \"\(action.intent.raw)\" will never run; "
                        + "the engine answers \(action.intent.raw) before the turn "
                        + "pipeline.")
            } else if DefaultActions.builtInIntents.contains(action.intent) {
                // Silenced by `overriding: true`, the author saying they know.
                // The rung stays exclusive, so nothing else changes. (#502)
                if !action.acknowledgesOverride {
                    actionWarnings.append(
                        "custom action for intent \"\(action.intent.raw)\" overrides the "
                            + "built-in default of the same intent.")
                }
            } else if actionOverrides[action.intent] != nil {
                actionWarnings.append(
                    "custom action for intent \"\(action.intent.raw)\" overrides an "
                        + "earlier custom action of the same intent.")
            }
            // Not a rung on the chain above, because it is the one complaint
            // that isn't exclusive with the others: a second line row on the
            // same stub intent has two things wrong with it and should hear
            // both. Reclaiming a stub verb with a *closure* is silent and stays
            // silent — that is a game taking the verb over. Reclaiming one with
            // a bare line is almost always a game that only wanted to change
            // the words, and paid the whole default for it: the reach guard,
            // the object's name, its number agreement and the
            // yourself/somebodyElse guards, all of which `text.stubs` keeps.
            // (#233)
            if case .line(let requiresObject, _) = action.kind {
                if DefaultActions.stubIntents.contains(action.intent) {
                    actionWarnings.append(
                        "default line for intent \"\(action.intent.raw)\" replaces the "
                            + "engine's stub verb; assign text.stubs.\(action.intent.raw) "
                            + "instead, which keeps the verb's own guards.")
                }
                // The mirror of ``StubVerb/namesObject``, which the engine's own
                // table is held to by review. A `naming:` line is a sentence
                // built out of the object's name and has nothing at all to say
                // without one, so a row using it under a verb that also parses
                // bare answers that command with the *parser's* failure — "I
                // didn't understand that sentence" — and charges a turn for it.
                // Neither half looks wrong on its own, which is why this is
                // checked here, the one place both are in scope.
                if requiresObject {
                    let bareRows = syntaxRules.filter {
                        $0.intent == action.intent && !$0.elements.contains(.directObject)
                    }
                    if let bare = bareRows.first {
                        actionWarnings.append(
                            "the default line for intent \"\(action.intent.raw)\" names its "
                                + "object, but the verb row \"\(bare.patternDescription)\" "
                                + "takes none; that command would answer with a parse error. "
                                + "Use action(.\(action.intent.raw), orBare:naming:), which "
                                + "asks for both halves.")
                    }
                }
            }
            actionOverrides[action.intent] = action
        }

        // Phase 3c — collect the status-footer fields. Closures, not values:
        // a field is read at display time, inside a live frame (see
        // `GameDefinition.statusFields`). Bundles come from `content`, like
        // everything else a bundle declares. Plugins are the exception, and
        // deliberately so: a plugin is spliced by hand everywhere else, but a
        // status field changes nothing about the game and has no host block to
        // be spliced into, so it is read off the host's stored properties —
        // the same Mirror walk that catches an unlisted bundle above. Anything
        // that is both is already counted as a bundle.
        var statusFields: [@Sendable () -> [(String, String)]] = modules.map { module in
            let namespace = module.namespace
            return { Ctx.owned(namespace) { module.statusFields } }
        }
        for (_, plugin) in plugins {
            statusFields.append { plugin.statusFields }
        }

        // Phase 4 — evaluate the rules block inside a registration frame, so
        // any stray live reads see the initial state rather than trapping.
        let cast = Set(items.filter { $0.key != .player && $0.value.isActor }.keys)
        var definition = GameDefinition(
            title: game.title,
            tagline: game.tagline,
            intro: game.intro,
            maxScore: game.maxScore,
            text: game.text,
            locations: locations,
            items: items,
            castIDs: cast,
            orderTakerIDs: cast.filter { items[$0]?.takesOrders == true },
            pronounIDs: Dictionary(
                grouping: items.compactMap { id, item in item.pronoun.map { ($0, id) } },
                by: \.0
            ).mapValues { Set($0.map(\.1)) },
            exits: exits,
            reachableRooms: Set(
                exits.values.flatMap(\.values).compactMap { target in
                    switch target {
                    case .to(let destination), .door(let destination, _),
                        .conditional(let destination, _, _):
                        destination
                    // A dynamic exit names no room until it runs, so it can
                    // contribute none — documented on `exit(_:mapsTo:toward:)`.
                    case .blocked, .dynamic:
                        nil
                    }
                }),
            secretExits: secretExits,
            globals: globals,
            playerStart: playerStart,
            rules: RuleTable(),
            registry: registry,
            vocabulary: vocabulary,
            syntaxRules: syntaxRules,
            actionOverrides: actionOverrides,
            statusFields: statusFields,
            warnings: verbWarnings + vocabularyWarnings + traitWarnings + actionWarnings,
            onDeath: { game.onDeath() })

        let registrationFrame = TurnFrame(
            definition: definition, state: state,
            // Registration describes nothing, so the mode is inert.
            descriptionMode: .brief)
        let (declaredRules, declaredTimers, declaredScores) = Ctx.$frame.withValue(
            registrationFrame
        ) { () -> ([Rule], [(String?, TimedEvent)], [Int]) in
            // Each rule, action and timer body is filed under its owner: the
            // game's own (`nil`) or the declaring bundle's namespace. The
            // `owned(by:)` wrappers bind that owner while the body runs, so a
            // bundle's rules start its timers by the bare literal it declared
            // even when another bundle uses the same name.
            let ownedRules =
                [(nil, game.rules.rules)]
                + modules.map { ($0.namespace as String?, $0.rules.rules) }
            let rules: [Rule] =
                ownedRules.flatMap { namespace, ruleList in
                    ruleList.map { $0.owned(by: namespace) }
                }
            let timers: [(String?, [TimedEvent])] =
                [(nil, game.timers)]
                + modules.map { ($0.namespace as String?, $0.timers) }
            let namedTimers: [(String?, TimedEvent)] = timers.flatMap {
                namespace, events in events.map { (namespace, $0.owned(by: namespace)) }
            }
            // Content that can total its own awards is asked here rather than
            // later, because the totals may be declared as item traits and a
            // trait read needs a live frame.
            let declaredItems = Array(registry.items.values)
            let scores: [Int] = modules.compactMap {
                ($0 as? ScoreDeclaring)?.declaredMaxScore(items: declaredItems)
            }
            return (rules, namedTimers, scores)
        }
        _ = registrationFrame.retire()  // discard any stray writes

        var table = RuleTable()
        var ruleDiagnostics: [String] = []

        // Files a rule whose work is a payload rather than a body —
        // `describe { … }`, `presence { … }`, `reach { … }` — into the given
        // slot, reporting the same two conflicts wherever it is used: the static
        // trait it competes with is already present, or the entity declares the
        // rule twice. A phase with no competing trait passes `hasStaticText:
        // false`, and its `trait` name is never printed.
        func file<Payload>(
            _ id: EntityID, noun: String, rule kind: String, trait: String,
            hasStaticText: Bool,
            into slot: WritableKeyPath<RuleTable, [EntityID: Payload]>,
            _ payload: Payload?
        ) {
            if hasStaticText {
                ruleDiagnostics.append(
                    "\(noun) \"\(id)\" declares both a static \(trait) and a "
                        + "\(kind) { … } rule; a \(noun) may have only one.")
            } else if table[keyPath: slot][id] != nil {
                ruleDiagnostics.append(
                    "\(noun) \"\(id)\" declares more than one \(kind) { … } rule.")
            } else if let payload {
                table[keyPath: slot][id] = payload
            }
        }

        // A two-state trait is the static text's slot said twice, so the two are
        // exclusive the way the text and a `describe { … }` rule are — judged
        // here, beside that pair. And an `Actor` key path names a Bool only a
        // person carries: on anything else there is no proxy to apply it to.
        for (id, item) in sortedItems {
            if item.description != nil, item.twoStateDescription != nil {
                ruleDiagnostics.append(
                    "item \"\(id)\" declares both description(…) and "
                        + "description(when:_:otherwise:); an item may have only one.")
            }
            if item.firstSight != nil, item.twoStateFirstSight != nil {
                ruleDiagnostics.append(
                    "item \"\(id)\" declares both firstSight(…) and "
                        + "firstSight(when:_:otherwise:); an item may have only one.")
            }
            for (pair, channel) in item.twoStateTexts where pair.needsActor && !item.isActor {
                ruleDiagnostics.append(
                    "item \"\(id)\" declares \(channel.traitName)(when: \(pair.conditionName), …) "
                        + "but is not an actor; only an Actor has that Bool.")
            }
        }

        for rule in declaredRules {
            // A rule's scope token is opaque, so an unresolved attachment can't
            // be named — but the phase and the intents it watches identify which
            // rule it is, giving the author an anchor to find in their source.
            let watched = rule.intents.map(\.raw).sorted()
            let ruleDescriptor =
                watched.isEmpty
                ? "a \(rule.phase) rule"
                : "a \(rule.phase) rule (watching \(watched.joined(separator: ", ")))"

            switch rule.scope {
            case .item(let token):
                guard let id = registry.id(for: token), registry.items[id] != nil else {
                    ruleDiagnostics.append(
                        Self.unregistered("\(ruleDescriptor) is attached to an item"))
                    continue
                }
                switch rule.phase {
                case .before: table.itemBefore[id, default: []].append(rule)
                case .after: table.itemAfter[id, default: []].append(rule)
                case .describe:
                    // Named by the trait actually written, so the author can
                    // grep for it: the two-state form is static text too.
                    file(
                        id, noun: "item", rule: "describe",
                        trait: items[id]?.twoStateDescription != nil
                            ? "description(when:_:otherwise:)" : "description(…)",
                        hasStaticText: items[id]?.description != nil
                            || items[id]?.twoStateDescription != nil,
                        into: \.itemDescribe, rule.describeBody)
                case .presence:
                    file(
                        id, noun: "item", rule: "presence",
                        trait: items[id]?.twoStateFirstSight != nil
                            ? "firstSight(when:_:otherwise:)" : "firstSight(…)",
                        hasStaticText: items[id]?.firstSight != nil
                            || items[id]?.twoStateFirstSight != nil,
                        into: \.itemPresence, rule.describeBody)
                case .reach:
                    // No competing trait: reach has no static spelling.
                    file(
                        id, noun: "item", rule: "reach", trait: "",
                        hasStaticText: false,
                        into: \.itemReach, rule.reachRule)
                case .beforeEachTurn, .afterEachTurn, .onEnter:
                    ruleDiagnostics.append(
                        "item \"\(id)\" has a \(rule.phase) rule, which only "
                            + "locations support.")
                }
            case .location(let token):
                guard let id = registry.id(for: token), registry.locations[id] != nil else {
                    ruleDiagnostics.append(
                        Self.unregistered("\(ruleDescriptor) is attached to a location"))
                    continue
                }
                switch rule.phase {
                case .before: table.locationBefore[id, default: []].append(rule)
                case .after: table.locationAfter[id, default: []].append(rule)
                case .beforeEachTurn: table.locationBeforeEachTurn[id, default: []].append(rule)
                case .afterEachTurn: table.locationAfterEachTurn[id, default: []].append(rule)
                case .onEnter: table.locationOnEnter[id, default: []].append(rule)
                case .describe:
                    file(
                        id, noun: "location", rule: "describe", trait: "description(…)",
                        hasStaticText: locations[id]?.description != nil,
                        into: \.locationDescribe, rule.describeBody)
                case .presence, .reach:
                    ruleDiagnostics.append(
                        "location \"\(id)\" has a \(rule.phase) rule, which only items "
                            + "and actors support.")
                }
            case .world:
                switch rule.phase {
                case .before, .beforeEachTurn: table.worldBefore.append(rule)
                case .after: table.worldAfter.append(rule)
                case .afterEachTurn: table.worldAfterEachTurn.append(rule)
                case .onEnter, .describe, .presence, .reach:
                    ruleDiagnostics.append(
                        "a world-level \(rule.phase) rule is not supported.")
                }
            }
        }

        // Timers: the schedule keeps bare names wherever they are
        // unambiguous, because a bundle's own rules start them by the
        // literal string it declared. A bare name two owners both declare
        // cannot stay bare — each bundle-owned declaration moves into its
        // namespace ("Clock.roam") while the game's own stays bare, and a
        // body running for its owner resolves the bare literal against that
        // owner first (`Ctx.namespace`). One owner declaring a name twice is
        // still the collision to catch. Zero- or negative fuse counts can
        // never fire and are wiring errors too.
        let namesByOwner: [String: [(String?, TimedEvent)]] = declaredTimers.reduce(into: [:]) {
            $0[$1.1.name, default: []].append($1)
        }
        var timers: [String: TimedEvent] = [:]
        for (name, declarations) in namesByOwner.sorted(by: { $0.key < $1.key }) {
            if Set(declarations.map(\.0)).count < declarations.count {
                ruleDiagnostics.append(
                    "two timers are both named \"\(name)\"; timer names must be "
                        + "unique within the game and within each bundle.")
                continue
            }
            for (owner, event) in declarations {
                if case .fuse(let turns) = event.kind, turns < 1 {
                    ruleDiagnostics.append(
                        "fuse \"\(name)\" declares after: \(turns); a fuse needs "
                            + "at least one turn.")
                    continue
                }
                // A running fuse's count rides in every save, and a restore
                // refuses a count past `WorldState.counterLimit`. A declared
                // count that large is either carried into a save no restore
                // will accept, or overridden at every start and never used at
                // all. Neither is what the author meant, so the declaration is
                // refused here, as `after: 0` is. Left to run, the first case
                // surfaces as a bare "Restore failed." on a file the game
                // wrote itself, naming neither the fuse nor the bound.
                if case .fuse(let turns) = event.kind, turns > WorldState.counterLimit {
                    ruleDiagnostics.append(
                        "fuse \"\(name)\" declares after: \(turns); a running fuse's count is "
                            + "carried by every save and may not exceed "
                            + "\(WorldState.counterLimit).")
                    continue
                }
                // A bare declaration can land on the key another owner's
                // namespaced declaration produces (the game names a timer
                // "Clock.roam" while "roam" is contested) — fatal, because
                // whichever writes second silently takes the schedule slot.
                let key: String
                if let owner, declarations.count > 1 {
                    key = "\(owner).\(name)"
                } else {
                    key = name
                }
                if timers[key] != nil {
                    ruleDiagnostics.append(
                        "two timers both resolve to \"\(key)\"; a bare timer name "
                            + "must not collide with a bundle's namespaced timer key.")
                    continue
                }
                timers[key] = event
            }
        }

        guard ruleDiagnostics.isEmpty else {
            throw BootstrapError(diagnostics: ruleDiagnostics)
        }

        // A two-state trait is lowered into the slot its rule form fills, and
        // nothing downstream can tell the two apart: `describedText` finds the
        // closure where it looks for a `describe { … }`, so the runtime
        // override still wins and the reentry guard still brackets it. The checks below
        // — `alwaysDescribed` with nothing to print, a listing line the map
        // buries — read the same slot and so judge the trait for free. After
        // the throw above, so a slot is known empty: the trait beside a rule
        // is already fatal, and a non-actor never reaches `Actor(item)`.
        for (id, item) in sortedItems
        where item.twoStateDescription != nil || item.twoStateFirstSight != nil {
            guard let proxy = registry.items[id] else { continue }
            if let pair = item.twoStateDescription {
                table.itemDescribe[id] = pair.lowered(onto: proxy)
            }
            if let pair = item.twoStateFirstSight {
                table.itemPresence[id] = pair.lowered(onto: proxy)
            }
        }

        // A #verb-declared intent's rows reach the parser only when a verbs
        // block lists it, so a rule (or custom action) watching an intent no
        // row produces is usually that forgotten listing. Non-fatal: nothing
        // breaks, the rule just never fires from typed input.
        let producedIntents = Set(syntaxRules.map(\.intent))
        var watchedIntents: Set<Intent> = []
        for rule in declaredRules {
            watchedIntents.formUnion(rule.intents)
        }
        watchedIntents.formUnion(customActions.map(\.intent))
        let engineRuleIntents = Set(declaredRules.flatMap(\.intents))
            .intersection(DefaultActions.engineIntents)
        for intent in engineRuleIntents.sorted(by: { $0.raw < $1.raw }) {
            definition.warnings.append(
                "a rule watches engine-level intent \"\(intent.raw)\", which the engine "
                    + "handles before the turn pipeline — that rule will never run.")
        }

        let deadIntents =
            watchedIntents
            .subtracting(producedIntents)
            .subtracting(DefaultActions.handledIntents)
        for intent in deadIntents.sorted(by: { $0.raw < $1.raw }) {
            definition.warnings.append(
                "a rule watches intent \"\(intent.raw)\", but no verb row produces "
                    + "it; if it was declared with #verb, list .\(intent.raw) in a "
                    + "verbs block.")
        }

        // The mirror of the check above: a row the parser can match whose
        // intent nothing anywhere answers. Typing it reaches stage 4, which
        // has no handler, no stub line and no override to offer, so the
        // player gets the engine's fall-back line and a free turn — correct,
        // but never what the author meant by adding the verb.
        //
        // Deliberately keyed on intents something *names*. A rule that answers
        // one noun and leaves the rest to the fall-back is the documented
        // pattern and warns nothing; a catch-all rule (empty `intents`, which
        // `Rule.matches` treats as "any") names no intent, so a game's
        // `world.beforeEachTurn` cannot quietly switch this check off.
        let unansweredIntents =
            producedIntents
            .subtracting(watchedIntents)
            .subtracting(DefaultActions.handledIntents)
            .subtracting(DefaultActions.engineIntents)
        for intent in unansweredIntents.sorted(by: { $0.raw < $1.raw }) {
            definition.warnings.append(
                "a verb row produces intent \"\(intent.raw)\", but nothing answers "
                    + "it; give it an action(.\(intent.raw)) or a rule, or the verb "
                    + "just prints the engine's fall-back line.")
        }

        // `alwaysDescribed` un-hides a long description on revisits. A room with
        // no long description at all — no `description(…)` trait, no
        // `describe { … }` rule — has nothing for it to un-hide, and the author
        // who meant to attach one will otherwise find out from a transcript that
        // reads identically with the trait and without it. Checked here rather
        // than beside the other trait warnings because it needs the rule table,
        // which is assembled above.
        let mutelyAlwaysDescribed = locations.compactMap { id, location in
            location.isAlwaysDescribed && location.description == nil
                && table.locationDescribe[id] == nil ? id : nil
        }
        for id in mutelyAlwaysDescribed.sorted() {
            definition.warnings.append(
                "location \"\(id)\" declares alwaysDescribed but has no description(…) "
                    + "trait and no describe { … } rule; the flag has nothing to print.")
        }

        // `alwaysListed` is the same trade one channel over: it keeps a
        // listing paragraph printing past the first touch, so an item with no
        // listing paragraph of its own has nothing for it to keep, and the
        // author finds out from a transcript that reads the same either way.
        // Actors are left out: the trait keeps nothing on one whether or not it
        // has a listing line, and the actor-trait warning above says so — this
        // one would be a second sentence about the same declaration.
        let mutelyAlwaysListed = items.compactMap { id, item in
            !item.isActor && item.isAlwaysListed && item.firstSight == nil
                && table.itemPresence[id] == nil ? id : nil
        }
        for id in mutelyAlwaysListed.sorted() {
            definition.warnings.append(
                "item \"\(id)\" declares alwaysListed but has no firstSight(…) trait "
                    + "and no presence { … } rule; the flag has nothing to keep.")
        }

        // A room description lists what stands in the room and what those
        // things hold, and goes no deeper — one level, deliberately, because a
        // recursive listing reads as a manifest rather than a scene. So a
        // `firstSight(…)` or `presence { … }` on something the map buries below
        // that boundary compiles, reads as live, and can never print a word.
        // Warned about for the same reason as `alwaysDescribed` above: the
        // silence is indistinguishable from the line working.
        //
        // Only a chain that reaches a room is judged. An item that starts
        // offstage or in somebody's hands has no static room position for the
        // map to be wrong about, and play may well put it where the line works.
        func holderChain(of id: EntityID) -> [HolderLink]? {
            var chain: [HolderLink] = []
            var visited: Set<EntityID> = []
            var current = id
            // No chain reaching here can circle — a placement cycle is a fatal
            // diagnostic in the map phase above, so the build has already
            // thrown. The visited set stays as the cheap guard against that
            // check regressing, and is how `Visibility` and
            // `WorldState.isPossession` protect their own placement walks.
            while visited.insert(current).inserted {
                let link: HolderLink
                switch state.placements[current] {
                case .room: return chain
                case .on(let holder): link = ("on", holder)
                case .inside(let holder): link = ("inside", holder)
                case .heldBy, .nowhere, nil: return nil
                }
                chain.append(link)
                current = link.holder
            }
            return nil
        }

        for (id, item) in sortedItems {
            let channel: String? =
                if item.firstSight != nil {
                    "firstSight(…)"
                } else if item.twoStateFirstSight != nil {
                    "firstSight(when:_:otherwise:)"
                } else if table.itemPresence[id] != nil {
                    "a presence { … } rule"
                } else {
                    nil
                }
            guard let channel, let chain = holderChain(of: id), chain.count > 1 else { continue }
            definition.warnings.append(
                Self.buriedListingLine(
                    id, isActor: item.isActor, declaring: channel, under: chain))
        }

        // `maxScore` is read before any rule can run, so on its own it is the
        // author's arithmetic and nothing verifies it. Content conforming to
        // `ScoreDeclaring` knows its own award table; where one exists, the two
        // numbers must agree. Non-fatal — nothing breaks in play, and a
        // deliberately unreachable ceiling stays shippable.
        let declaredScore = declaredScores.reduce(0, +)
        if !declaredScores.isEmpty, declaredScore != game.maxScore {
            let drift = declaredScore - game.maxScore
            let consequence =
                drift > 0
                ? "\(drift) point(s) can be scored past the maximum"
                : "\(-drift) point(s) of the maximum are unreachable"
            definition.warnings.append(
                "the game's maxScore is \(game.maxScore), but its scoring content "
                    + "declares awards totalling \(declaredScore); \(consequence).")
        }

        definition.rules = table
        definition.timers = timers
        for (key, event) in timers where event.autostart {
            switch event.kind {
            case .fuse(let turns): state.activeFuses[key] = turns
            case .daemon: state.activeDaemons.insert(key)
            }
        }
        return (definition, state)
    }

    /// The diagnostic for an `EntityID` claimed by two declarations — the
    /// game and a bundle, or two different bundles.
    private static func collision(_ id: EntityID, _ first: String, _ second: String) -> String {
        "entity \"\(id)\" is declared by both \(first) and \(second)."
    }

    /// The diagnostic for two or more content bundles that prefix their
    /// entity IDs with the same namespace — every property name they share
    /// mints one ID, and one bundle's declaration silently loses.
    private static func sharedNamespace(_ namespace: String, _ owners: [String]) -> String {
        // "A and B" for two, "A, B and C" for more — the check is per namespace,
        // so any number of bundles can land in one of these.
        let named = owners.dropLast().joined(separator: ", ") + " and " + (owners.last ?? "")
        return "content bundles \(named) share the namespace \"\(namespace)\", so every "
            + "property name any two of them have in common mints one entity ID and only "
            + "one of those declarations survives; override `var namespace` to give each "
            + "bundle its own."
    }

    /// The diagnostic for a map entry or rule whose target the reflection walk
    /// never saw.
    ///
    /// One builder for all four sites — two map resolutions and two rule
    /// scopes — because the sentence has to stay identical across them: the
    /// only wrong guess it can send an author on is a different one.
    ///
    /// - Parameter subject: what named the target, as the opening clause
    ///   ("the north exit from \"hall\" references a location").
    /// - Returns: the diagnostic line.
    private static func unregistered(_ subject: String) -> String {
        "\(subject) the bootstrap never registered; it must be a stored property of the "
            + "game, or of a content bundle the game both stores and lists in `var content`."
    }

    /// Every reference token the `Location`s, `Item`s, `Actor`s and `@Global`s
    /// stored directly on `subject` minted when they were constructed.
    ///
    /// A token is a class instance handed out once per declaration, so this set
    /// distinguishes two values of one `GameContent` type built by separate
    /// initializer calls — which is identity enough to tell a stored bundle
    /// from a fresh one, and one bundle listed twice from two bundles. It is
    /// empty for a bundle that declares no entities, and nothing else about a
    /// struct is comparable, so that case stays undecidable.
    ///
    /// - Parameter subject: the value to reflect over. Only its own stored
    ///   properties are read; a bundle it stores contributes nothing, so a
    ///   holder's set never subsumes the set of a bundle nested inside it.
    /// - Returns: one identifier per declaration, empty if there are none.
    private static func declarationTokens(of subject: Any) -> Set<ObjectIdentifier> {
        var tokens: Set<ObjectIdentifier> = []
        for child in Mirror(reflecting: subject).children {
            switch child.value {
            case let location as Location: tokens.insert(ObjectIdentifier(location.token))
            case let item as Item: tokens.insert(ObjectIdentifier(item.token))
            case let actor as Actor: tokens.insert(ObjectIdentifier(actor.token))
            case let global as AnyGlobal: tokens.insert(ObjectIdentifier(global.token))
            default: continue
            }
        }
        return tokens
    }

    /// How a diagnostic about a stored bundle names who is holding it: the
    /// game for a top-level property, or the containing bundle's type for one
    /// nested inside another.
    private static func holderPhrase(_ holder: String?) -> String {
        holder.map { "the content bundle \($0) stores" } ?? "the game stores"
    }

    /// The diagnostic for a bundle that is stored — by the game or by another
    /// bundle — but never listed in the game's `content` block, which registers
    /// nothing it declares.
    ///
    /// - Parameters:
    ///   - path: how the author reaches the bundle from the game, which is also
    ///     the expression to add to `content` (`attic`, or `outer.sub`).
    ///   - type: the bundle's type name.
    ///   - holder: the type of the bundle holding it, or `nil` at the top level.
    /// - Returns: the diagnostic line.
    private static func unlistedBundle(
        _ path: String, _ type: String, heldBy holder: String?
    ) -> String {
        "\(holderPhrase(holder)) \"\(path)\" (\(type)), a content bundle the game never "
            + "lists in its content block; nothing it declares — rooms, items, globals, "
            + "rules, verbs, timers — is registered. Add \(path) to `var content`."
    }

    /// The diagnostic for a stored bundle whose type is listed in `content`
    /// but as some other instance of that type.
    ///
    /// The namespace matches, so every entity ID the author expects does exist;
    /// what does not match is the tokens, which is why the failure surfaces at
    /// the host's own map and rule references rather than here. Two authoring
    /// mistakes land here and the bootstrap cannot tell them apart, so the line
    /// states both: `content` constructed a fresh value where it meant the
    /// stored property, or the game means to hold two instances of the type and
    /// has not given them separate namespaces.
    private static func freshInstanceBundle(
        _ path: String, _ type: String, heldBy holder: String?
    ) -> String {
        "\(holderPhrase(holder)) \"\(path)\" (\(type)) but the game's content block "
            + "yields a different \(type) instance; each Location, Item, Actor and "
            + "@Global mints its reference token when it is constructed, so the tokens "
            + "registered are the other instance's and every map entry and rule written "
            + "against \(path) resolves to nothing. If the two were meant to be one "
            + "bundle, yield the stored property — `var content { \(path) }` — instead of "
            + "constructing a new one. If the game means to have two \(type) bundles, "
            + "list this one too and override `var namespace` on it, since two \(type) "
            + "bundles under one namespace collide."
    }

    /// The diagnostic for one bundle instance listed more than once in
    /// `content`, which the namespace check used to read as two bundles.
    private static func duplicateListing(_ type: String, _ count: Int) -> String {
        "content lists one and the same \(type) instance \(count) times; a bundle is "
            + "registered once however often it is named. Remove the extra listing."
    }

    /// The diagnostic for two or more listings of one bundle type that declares
    /// no entities at all, where the bootstrap cannot tell a repeat from a
    /// second instance.
    ///
    /// Identity comes from the reference tokens a bundle's declarations mint,
    /// and a bundle with no declarations mints none, so both readings are
    /// stated with their own cure rather than one being guessed at.
    private static func undecidableListing(
        _ type: String, _ namespace: String, _ count: Int
    ) -> String {
        "content lists \(count) \(type) bundles under the namespace \"\(namespace)\", and "
            + "\(type) declares no stored location, item, actor or global, so the bootstrap "
            + "cannot tell one instance listed \(count) times from \(count) instances. If "
            + "it is one, remove the extra listing; if they are separate instances, "
            + "override `var namespace` to give each its own."
    }

    /// One step of a placement chain: how a thing sits in its holder, and
    /// which thing that is.
    fileprivate typealias HolderLink = (preposition: String, holder: EntityID)

    /// The warning for a listing line declared below the room describer's
    /// reach. `chain` runs from the item's own holder outward to the thing
    /// standing in the room, so its length is how far down the item sits.
    private static func buriedListingLine(
        _ id: EntityID,
        isActor: Bool,
        declaring channel: String,
        under chain: [HolderLink]
    ) -> String {
        let path = chain.map { "\($0.preposition) \"\($0.holder)\"" }.joined(separator: ", ")
        return "\(isActor ? "actor" : "item") \"\(id)\" declares \(channel) but the map "
            + "places it \(chain.count) levels below the room — \(path); a room description "
            + "lists what stands in the room and what those things hold, and goes no "
            + "deeper, so the line has nowhere to print."
    }

    /// The diagnostic for a set of placements that close a loop, naming every
    /// link in it the way ``buriedListingLine(_:isActor:declaring:under:)``
    /// names a holder chain — so the author sees which declarations close the
    /// loop rather than which item the walk happened to reach first.
    private static func placementCycle(_ loop: [(id: EntityID, link: HolderLink)]) -> String {
        let path =
            loop
            .map { "\"\($0.id)\" \($0.link.preposition) \"\($0.link.holder)\"" }
            .joined(separator: ", ")
        return "the map closes a placement cycle: \(path); nothing in a cycle is in any "
            + "room, so none of it can ever be listed, reached, taken or seen, and no rule "
            + "can undo a placement that was never valid. Place "
            + (loop.count == 1 ? "it" : "one of them") + " in a room."
    }

    /// The diagnostic for a declaration that claims the reserved `"player"`
    /// ID, which `Placement.heldBy(.player)` needs for itself.
    private static func reservedPlayerID(_ owner: String) -> String {
        "\"player\" is a reserved entity ID (declared by \(owner)); rename this declaration."
    }

    /// Names every row on the merged table that only respells one above it.
    ///
    /// A row that differs from another in nothing but how a preposition is
    /// spelled is dead on arrival: candidate selection compares canonical
    /// spellings and equal specificity keeps table order, so the second row
    /// never fires. ``dedupedLastWins`` cannot see it, keying on the exact
    /// pattern — which is right, because silently dropping the row is what
    /// would make the mistake cost an author a debugging session. Warned
    /// instead, and over the *merged* table, so a game colliding with a bundle
    /// or with a built-in is caught as readily as a game contradicting itself.
    ///
    /// - Parameter rules: the merged table, already deduped — an exact repeat
    ///   has been collapsed by then, so nothing is reported as a respelling of
    ///   itself.
    /// - Returns: one warning per dead row, naming it and the row it repeats.
    private static func respellingWarnings(_ rules: [SyntaxRule]) -> [String] {
        var firstSpelling: [SyntaxRule.Key: SyntaxRule] = [:]
        var warnings: [String] = []
        for rule in rules {
            let canonicalKey = rule.canonicalKey
            guard let original = firstSpelling[canonicalKey] else {
                firstSpelling[canonicalKey] = rule
                continue
            }
            warnings.append(
                "verb row \"\(rule.patternDescription)\" is "
                    + "\"\(original.patternDescription)\" respelled, and can never match: a "
                    + "pattern's preposition already answers to its synonyms.")
        }
        return warnings
    }

    /// A custom row that would ask its question in an abbreviation.
    ///
    /// A row's prompt speaks its own leading words unless the verb gave it a
    /// ``SyntaxRule/displayVerb``, which is right wherever those words are
    /// words — and nonsense where they are not: `["x", .directObject]` asks
    /// "What do you want to x?" The engine's own `.examine` answers that with
    /// the column, and a game has the same column on `#verb` and on
    /// `SyntaxRule` alike, so the warning names it.
    ///
    /// A one-letter word is the test, because no verb this engine prints is
    /// spelled with one and no longer abbreviation is safe to guess at. Only a
    /// row with a slot can prompt at all — bare `["x"]` never asks anything —
    /// and the engine's own rows are exempt because they are answered already;
    /// a game reclaiming `["x", .directObject]` is not, which is the point: the
    /// merge is last-wins, so that row would take the prompt back down with it.
    ///
    /// - Parameter verbs: the game's, bundles' and plugins' own rows.
    /// - Returns: one warning per row that would prompt with an abbreviation.
    private static func abbreviatedPromptWarnings(_ verbs: [SyntaxRule]) -> [String] {
        verbs.compactMap { rule in
            guard rule.literalWords.count < rule.elements.count,
                let abbreviation = rule.displayVerb.split(separator: " ").first(
                    where: { $0.count == 1 })
            else {
                return nil
            }
            return "custom verb \"\(rule.patternDescription)\" would ask \"What do you want to "
                + "\(rule.displayVerb)?\" — give the verb a displayVerb, so the question says a "
                + "word rather than \"\(abbreviation)\"."
        }
    }

    /// Keeps the last row for each `(verb, shape)` key, preserving relative
    /// order. Because the game's verbs follow the built-ins, a colliding game
    /// row replaces the built-in. Order is otherwise irrelevant — the parser
    /// re-sorts the table by specificity.
    private static func dedupedLastWins(_ rules: [SyntaxRule]) -> [SyntaxRule] {
        var lastIndex: [SyntaxRule.Key: Int] = [:]
        for (index, rule) in rules.enumerated() {
            lastIndex[rule.key] = index
        }
        return rules.enumerated()
            .filter { lastIndex[$0.element.key] == $0.offset }
            .map(\.element)
    }
}
