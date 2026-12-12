/// A thing in the world.
///
/// Like ``Location``, an `Item` value is both the declaration
/// (`let cloak = Item { … }`) and the live reference used in rule bodies
/// (`hook.holds(cloak)`).
public struct Item: Sendable, Equatable {
    let token: RefToken
    let traits: [ItemTrait]

    /// Declares an item from a block of traits (`Item { name(…) }`).
    ///
    /// - Parameter traits: the trait block describing the item.
    public init(@ItemBuilder _ traits: () -> [ItemTrait] = { [] }) {
        self.token = RefToken()
        self.traits = traits()
    }

    /// The item-shaped view of an existing declaration — `Actor` uses this
    /// to share one token (and so one identity) with its item storage. No
    /// new token is minted.
    init(token: RefToken, traits: [ItemTrait]) {
        self.token = token
        self.traits = traits
    }

    /// Two items are equal when they share the same declaration identity.
    public static func == (lhs: Item, rhs: Item) -> Bool {
        lhs.token === rhs.token
    }

    /// The item's ``EntityID``. Unique across the world, where ``name`` is
    /// display text two items may share and an author may reword between
    /// builds — so this is what persistent per-item state keys on.
    package var id: EntityID {
        Ctx.current.id(for: token, describing: "Item")
    }

    /// Binds the frame once per access. Reaching the frame at all takes the
    /// frame lock — `Ctx.current` reads `isAlive` through it, where the
    /// registry lookup that follows is a plain dictionary read — so neither
    /// this nor `id` may be evaluated inside a `with` closure.
    var resolved: (frame: TurnFrame, id: EntityID) {
        let frame = Ctx.current
        return (frame, frame.id(for: token, describing: "Item"))
    }

    // MARK: - Live state

    /// The item's display name.
    public var name: String {
        let (frame, id) = resolved
        return frame.displayName(of: id)
    }

    /// The name behind its definite article — "the brass lantern", or
    /// "Mrs. Vane" for an item declared `properName`. The form the engine's
    /// stock lines are given, and the one a rule's own prose usually wants.
    public var definiteName: String {
        let (frame, id) = resolved
        return frame.definiteName(of: id)
    }

    /// The name behind its indefinite article — "a brass lantern", or
    /// "Mrs. Vane" for an item declared `properName`. The form the room and
    /// inventory listings use.
    public var indefiniteName: String {
        let (frame, id) = resolved
        return frame.indefiniteName(of: id)
    }

    /// True if the item's name is a proper name, so no article precedes it.
    public var isProperName: Bool {
        let (frame, id) = resolved
        return frame.isProperName(id)
    }

    /// True if the item's name is grammatically plural, so the verbs in a line
    /// about it agree in the plural.
    public var isPlural: Bool {
        let (frame, id) = resolved
        return frame.isPlural(id)
    }

    /// The definite name paired with its number, for a line whose verb has to
    /// agree with it — "the rails" plus the fact that they are plural.
    public var definiteNoun: GameText.Noun {
        let (frame, id) = resolved
        return frame.definiteNoun(of: id)
    }

    /// The indefinite name paired with its number, for a line that generalizes
    /// rather than points — "a rubber raft" plus the fact that it is singular.
    public var indefiniteNoun: GameText.Noun {
        let (frame, id) = resolved
        return frame.indefiniteNoun(of: id)
    }

    /// The item's examine/read text. Assigning replaces it for the rest of
    /// the game.
    public var description: String {
        get {
            let (frame, id) = resolved
            return frame.describedText(of: id)
        }
        nonmutating set {
            let (frame, id) = resolved
            frame.with { $0.state.descriptionOverrides[id] = newValue }
        }
    }

    /// True if the player is carrying the item (including worn items).
    public var isHeld: Bool {
        let (frame, id) = resolved
        return frame.with { $0.state.placements[id] == .heldBy(.player) }
    }

    /// True if the player could put a hand on the item from where they are
    /// standing: carried, lying in the room, or on or inside something open
    /// here — **to any depth**. This is the set the default actions gate on, so
    /// a rule that guards with it refuses exactly where `take` would. In the
    /// dark it is only what the player is carrying.
    ///
    /// Ask this rather than rebuilding it from ``isHeld``, ``isIn(_:)`` and
    /// ``holds(_:)``; <doc:ContainersDoorsAndLocks> says why.
    public var isReachable: Bool {
        let (frame, id) = resolved
        return Visibility.isReachable(id, frame: frame)
    }

    /// True if `actor` could put a hand on the item from the room they are
    /// standing in: in their own hands, lying in that room, or on or inside
    /// something open there — **to any depth**, as ``isReachable``.
    ///
    /// Two things differ from the player's own reach. Darkness does not gate
    /// it: an unlit room stops the player's eyes, not somebody else's arm. And
    /// what the *player* is holding is not in it — lifting from those hands is
    /// stealing, which is a plugin's job, the same rule that keeps another
    /// actor's hands out of ``isReachable``. A thief wants both sets:
    ///
    /// ```swift
    /// let loot = treasures.filter { $0.isReachable || $0.isReachable(from: thief) }
    /// ```
    ///
    /// An actor who is in no room at all — held, contained, or ``Actor/vanish()``ed
    /// — reaches only what they are carrying.
    public func isReachable(from actor: Actor) -> Bool {
        let (frame, id) = resolved
        return Visibility.isReachable(id, from: actor.asItem.id, frame: frame)
    }

    /// True if the player could see the item from where they are standing:
    /// everything ``isReachable``, plus what's behind the glass of a closed
    /// `transparent` container, plus whatever an actor in the room is holding.
    ///
    /// This one is about what the player can *watch*; ``isReachable`` is about
    /// what they can *touch*.
    public var isVisible: Bool {
        let (frame, id) = resolved
        return Visibility.isVisible(id, frame: frame)
    }

    /// True if the player is wearing the item.
    public var isWorn: Bool {
        let (frame, id) = resolved
        return frame.with { $0.state.wornItems.contains(id) }
    }

    /// True if the item is a container (things can be put inside it).
    public var isContainer: Bool {
        let (frame, id) = resolved
        return frame.definition.items[id]?.isContainer == true
    }

    /// True if this item is a door — the front door, the trap door, the grating.
    ///
    /// Either the map says so, by hanging a way through on the thing
    /// (`hall.north(garden, via: frontDoor)`), or the item declares ``door``.
    /// The first covers every door a player can walk through, which is why most
    /// games never declare the second.
    ///
    /// It answers the same for every room, which is deliberate. A rule that
    /// wants "a door *here*" — the one the player could walk through from where
    /// they stand — wants the room's exits, not this. What this is for is the
    /// question a verb asks about the thing in front of it: knocking on a door
    /// is a different act from knocking on a bench, wherever either is standing.
    public var isDoor: Bool {
        let (frame, id) = resolved
        return frame.definition.items[id]?.isDoor == true
    }

    /// True if the item can be picked up — anything that isn't scenery or an
    /// actor. The inverse of "a fixture," useful for telling loose floor items
    /// from the furniture.
    public var isTakable: Bool {
        let (frame, id) = resolved
        return frame.definition.items[id]?.isTakable == true
    }

    /// True if this is a person — declared as an ``Actor`` rather than an
    /// ``Item``. Actors are stored in the item registry and reach rules
    /// through the same object slots, so this is what tells "ask the butler"
    /// from "ask the lamp."
    public var isActor: Bool {
        let (frame, id) = resolved
        return frame.definition.items[id]?.isActor == true
    }

    /// True if this is the player themselves. ``isActor`` is true for them
    /// too — they are a person — so any rule or plugin that means *somebody
    /// else* has to say so:
    ///
    /// ```swift
    /// try require(addressee.isActor && !addressee.isPlayer, else: "Nobody to tell.")
    /// ```
    public var isPlayer: Bool {
        self == Player().item
    }

    /// Whether the item is open. A container without the `openable` trait is
    /// always open; assigning to it is a no-op. An openable item reflects and
    /// updates the current open state.
    public var isOpen: Bool {
        get {
            let (frame, id) = resolved
            let definition = frame.definition
            return frame.with {
                Visibility.isOpen(id, definition: definition, state: $0.state)
            }
        }
        nonmutating set {
            let (frame, id) = resolved
            // Only openable items track an open flag; for anything else the
            // set is a no-op (a bare container is permanently open).
            guard frame.definition.items[id]?.isOpenable == true else { return }
            frame.with { scratch in
                if newValue {
                    scratch.state.openItems.insert(id)
                } else {
                    scratch.state.openItems.remove(id)
                }
            }
        }
    }

    /// Whether a `lightSource` item is currently lit. Reads false — and
    /// assigning is a no-op — for anything that isn't a light source. The
    /// raw setter changes only the light itself; it never describes the room
    /// or announces the change (the `turn on`/`turn off` default actions do
    /// that).
    public var isLit: Bool {
        get {
            let (frame, id) = resolved
            return frame.with { $0.state.litItems.contains(id) }
        }
        nonmutating set {
            let (frame, id) = resolved
            guard frame.definition.items[id]?.isLightSource == true else { return }
            frame.with { scratch in
                if newValue {
                    scratch.state.litItems.insert(id)
                } else {
                    scratch.state.litItems.remove(id)
                }
            }
        }
    }

    /// Whether the item is locked. Assigning to a non-lockable item is a no-op.
    public var isLocked: Bool {
        get {
            let (frame, id) = resolved
            return frame.with { $0.state.lockedItems.contains(id) }
        }
        nonmutating set {
            let (frame, id) = resolved
            guard frame.definition.items[id]?.isLockable == true else { return }
            frame.with { scratch in
                if newValue {
                    scratch.state.lockedItems.insert(id)
                } else {
                    scratch.state.lockedItems.remove(id)
                }
            }
        }
    }

    /// True if the player has ever picked up or moved the item.
    public var isTouched: Bool {
        let (frame, id) = resolved
        return frame.with { $0.state.touched.contains(id) }
    }

    /// True if a `hidden` item has been revealed. Always true for an item
    /// that was never declared `hidden`.
    public var isRevealed: Bool {
        let (frame, id) = resolved
        guard frame.definition.items[id]?.isHidden == true else { return true }
        return frame.with { $0.state.revealedItems.contains(id) }
    }

    /// Reveals a `hidden` item: it becomes perceivable in visibility and room
    /// descriptions until concealed again. A no-op for an item that isn't `hidden` —
    /// it writes nothing, so the turn's state is untouched.
    public func reveal() {
        let (frame, id) = resolved
        guard frame.definition.items[id]?.isHidden == true else { return }
        frame.with { _ = $0.state.revealedItems.insert(id) }
    }

    /// Conceals a `hidden` item again, removing it from visibility, parser
    /// scope and room descriptions. Its placement and other state are retained.
    /// A no-op for an item that was never declared `hidden`.
    public func conceal() {
        let (frame, id) = resolved
        guard frame.definition.items[id]?.isHidden == true else { return }
        frame.with { _ = $0.state.revealedItems.remove(id) }
    }

    /// True if the other item is on or inside this one.
    ///
    /// - Parameter item: the item to test.
    /// - Returns: true if it rests on or inside this one.
    public func holds(_ item: Item) -> Bool {
        let (frame, myID) = resolved
        let itemID = item.id
        return frame.with { scratch in
            scratch.state.placements[itemID] == .on(myID)
                || scratch.state.placements[itemID] == .inside(myID)
        }
    }

    /// The items resting on or inside this item, sorted by ID for stable
    /// iteration.
    public var contents: [Item] {
        let (frame, myID) = resolved
        let children = frame.with { scratch in
            scratch.state.containment().children(of: myID).sorted()
        }
        return children.compactMap { frame.definition.registry.items[$0] }
    }

    /// True if the item is directly in the location.
    ///
    /// - Parameter location: the room to test.
    /// - Returns: true if the item is directly there.
    public func isIn(_ location: Location) -> Bool {
        location.contains(self)
    }

    /// The room the item is ultimately in, or nil while it is offstage.
    ///
    /// The answer walks up the containment chain rather than reading one link,
    /// so it is the room in every case: an item lying on the floor answers the
    /// room it lies in, and a coin inside a sack on a table in the Hall answers
    /// the Hall too. Something in the player's hands answers wherever the player
    /// is standing, and something in an actor's hands answers wherever *they*
    /// are — which is the distinction ``Player/location`` cannot make on an
    /// item's behalf.
    ///
    /// `nil` means no room is at the top of that chain: the item has been
    /// ``vanish()``ed, or it is shut inside a container that has, or the hands
    /// carrying it belong to somebody who has left play.
    ///
    /// Note that this is not a scope or visibility question. An item locked in
    /// a closed box still answers the box's room, and so does one in the dark.
    /// For what the player can see or touch, ask ``isVisible`` or
    /// ``isReachable``; for direct containment only, ask ``isIn(_:)``.
    public var location: Location? {
        let (frame, id) = resolved
        guard let roomID = frame.with({ $0.state.room(of: id) }) else { return nil }
        return frame.definition.registry.locations[roomID]
    }

    private func requireNotPlayer(_ id: EntityID, operation: String) {
        if id == .player {
            fatalError(
                "Gnusto: cannot call \(operation) on player.item — the player has no item "
                    + "placement; move the player with player.location = … or try enter(…).")
        }
    }

    /// Moves the item directly to a location, bypassing the usual actions.
    ///
    /// Moving the vehicle the player has boarded moves its passenger — the
    /// river-current pattern; call `describeSurroundings()` after if the
    /// player should see the new banks. (`move(inside:)`, `move(onto:)`,
    /// and `vanish()` deliberately do NOT carry the player: a vehicle that
    /// leaves the room any other way strands its passenger on foot.)
    ///
    /// A player teleported out from under their vehicle was stranded at the
    /// moment they were moved, so this drags nobody: the boarding is already
    /// gone by the time the hull sets off after them.
    ///
    /// - Parameter location: the room to move the item into.
    public func move(to location: Location) {
        let (frame, id) = resolved
        requireNotPlayer(id, operation: "move(to:)")
        let locationID = location.id
        frame.with { scratch in
            if scratch.state.playerVehicle == id {
                // The hull is the one carrying them, so this is their walk too.
                scratch.walkPlayer(to: locationID)
            } else {
                scratch.state.place(id, .room(locationID))
            }
        }
    }

    /// Moves the item inside a container, bypassing the usual actions. Traps if
    /// the target is not a container, or if it is this item itself or sits
    /// somewhere under it, which would build a containment cycle.
    ///
    /// - Parameter container: the container to move the item into.
    public func move(inside container: Item) {
        let (frame, id) = resolved
        requireNotPlayer(id, operation: "move(inside:)")
        let containerID = container.holding(.container, moving: id, in: frame)
        frame.with { $0.state.place(id, .inside(containerID)) }
    }

    /// Moves the item onto a surface, bypassing the usual actions. Traps if the
    /// target is not a surface, or if it is this item itself or sits somewhere
    /// under it, which would build a containment cycle.
    ///
    /// - Parameter surface: the surface to move the item onto.
    public func move(onto surface: Item) {
        let (frame, id) = resolved
        requireNotPlayer(id, operation: "move(onto:)")
        let surfaceID = surface.holding(.surface, moving: id, in: frame)
        frame.with { $0.state.place(id, .on(surfaceID)) }
    }

    /// Resolves this item as a placement target, trapping unless it carries
    /// the trait the placement needs and the placement closes no containment
    /// cycle, and handing back its id.
    ///
    /// The trap used to say only what was wrong — "is not a container" — and
    /// left an author holding a declaration they had no reason to suspect. The
    /// half that says what to do instead is the half that does the work, so it
    /// is not a parameter: ``HolderTrait`` writes the whole sentence, and a
    /// caller has nothing to omit. Same lesson as ``declaredFuse(_:in:else:)``,
    /// taken one step further.
    ///
    /// The cycle half sits here for the same reason. `putIn` and `putOn` ask
    /// `WorldState.placementWouldCycle(_:under:)` and refuse in prose; a rule
    /// has no prose to refuse in, so it asks the same question and traps.
    /// ``move(inside:)``, ``move(onto:)`` and ``move(heldBy:)`` all come
    /// through here, so none of the three can be the one that forgets.
    ///
    /// - Parameters:
    ///   - holder: the trait the placement requires.
    ///   - moved: the item being placed under this one.
    ///   - frame: the live frame, passed rather than re-read — the caller is
    ///     holding it, and resolving an id takes the frame lock.
    /// - Returns: this item's id.
    fileprivate func holding(
        _ holder: HolderTrait, moving moved: EntityID, in frame: TurnFrame
    ) -> EntityID {
        let id = frame.id(for: token, describing: "Item")
        guard let definition = frame.definition.items[id], holder.isCarried(by: definition) else {
            fatalError(holder.diagnostic(for: id))
        }
        guard frame.with({ !$0.state.placementWouldCycle(moved, under: id) }) else {
            fatalError(holder.cycleDiagnostic(moving: moved, under: id))
        }
        return id
    }

    /// Moves the item into an entity's inventory, bypassing the usual actions.
    /// Traps if the target is not an actor, or if it sits somewhere under this
    /// item — handing a sack to somebody standing in it builds a containment
    /// cycle just as surely as putting the sack in itself.
    ///
    /// A worn item handed to anyone but the player stops being worn. Handed
    /// to `player.item`, it stays where it was and stays worn;
    /// ``moveToPlayer()`` takes it off.
    ///
    /// - Parameter holder: the entity to hold the item.
    public func move(heldBy holder: Item) {
        let (frame, id) = resolved
        requireNotPlayer(id, operation: "move(heldBy:)")
        let holderID = holder.holding(.actor, moving: id, in: frame)
        frame.with { $0.state.place(id, .heldBy(holderID)) }
    }

    /// Moves the item into an actor's inventory, bypassing the usual
    /// actions — how theft happens.
    ///
    /// - Parameter holder: the actor to hold the item.
    public func move(heldBy holder: Actor) {
        move(heldBy: holder.asItem)
    }

    /// Moves the item into the player's hands, bypassing the usual actions —
    /// the "you're suddenly holding this" moment (a lit match handed over, a
    /// summoned object). A worn item comes off and stays in the player's
    /// hands; `move(heldBy: player.item)` leaves it worn.
    public func moveToPlayer() {
        let (frame, id) = resolved
        requireNotPlayer(id, operation: "moveToPlayer()")
        frame.with { scratch in
            scratch.state.place(id, .heldBy(.player))
            scratch.state.wornItems.remove(id)
        }
    }

    /// Package-internal check for whether this item is an unconscious actor,
    /// allowing official plugins like `GnustoConversation` to honor
    /// `Actor.isUnconscious` on `command.directObject` / `indirectObject`.
    package var isUnconsciousActor: Bool {
        let (frame, id) = resolved
        return frame.with { $0.state.unconsciousActors.contains(id) }
    }

    /// Removes the item from play.
    public func vanish() {
        let (frame, id) = resolved
        requireNotPlayer(id, operation: "vanish()")
        frame.with { $0.state.place(id, .nowhere) }
    }

    /// Puts `other` exactly where this item is — the same room, hands,
    /// container or surface — and takes this one out of play. One thing
    /// becoming another: the boat for the punctured boat, the coal for the
    /// diamond, the gnome for the hole he left.
    ///
    /// Prefer it over `vanish()` plus a `move`, which cannot do the same job.
    /// ``location`` answers the *room* an item is in, which is all a `move(to:)`
    /// can aim at — so a hand-rolled swap drops the replacement on the floor
    /// when the original was sitting in a sack. The placement itself is what
    /// carries across here, hands and containers included.
    ///
    /// `other` inherits the placement and nothing else. It does not inherit
    /// worn state, so replacing something you are wearing leaves you holding
    /// the replacement rather than wearing it. Contents do not come across
    /// either: whatever was inside this item leaves play with it, so a caller
    /// meaning to salvage cargo moves it out first.
    ///
    /// Like `vanish()`, and unlike ``Item/move(to:)``, this does not carry a
    /// boarded player — a vehicle swapped out from under its passenger leaves
    /// them standing where they were.
    ///
    /// Replacing an item with itself does nothing. Replacing it with something
    /// it already sits under traps: a box inside a sack, replaced *by* that
    /// sack, would hand the sack a placement under itself, and a containment
    /// cycle shows itself far from the line that built it.
    ///
    /// - Parameter other: the item to put in this one's place.
    public func replace(with other: Item) {
        let (frame, id) = resolved
        let otherID = other.id
        requireNotPlayer(id, operation: "replace(with:)")
        requireNotPlayer(otherID, operation: "replace(with:)")
        guard otherID != id else { return }
        // Read the placement before `vanish()` overwrites it, and let `vanish()`
        // stay the one definition of leaving play.
        let placement = frame.with { $0.state.placements[id] ?? .nowhere }
        // The placement carries across whole, so it can hand `other` a holder
        // that is `other` itself or sits under it — the same cycle the `move`
        // overloads trap on, arrived at without naming a target.
        switch placement {
        case .heldBy(let holder), .on(let holder), .inside(let holder):
            if frame.with({ $0.state.placementWouldCycle(otherID, under: holder) }) {
                fatalError(replacementCycleDiagnostic(replacing: id, with: otherID))
            }
        case .room, .nowhere:
            break
        }
        vanish()
        frame.with { $0.state.place(otherID, placement) }
    }

    // MARK: - Map factories

    /// The item starts the game in a location.
    ///
    /// - Parameter location: where the item begins.
    /// - Returns: the map entry declaring the start.
    public func starts(in location: Location) -> MapEntry {
        MapEntry(kind: .placement(item: token, target: .location(location.token)))
    }

    /// The item starts the game on a surface.
    ///
    /// A holder that is not declared a `surface` is a fatal bootstrap
    /// diagnostic, and so is a chain of placements that closes a loop — two
    /// things placed in each other are in no room, so neither can ever be
    /// listed, reached, taken or seen.
    ///
    /// - Parameter item: the surface the item begins on.
    /// - Returns: the map entry declaring the start.
    public func starts(on item: Item) -> MapEntry {
        MapEntry(kind: .placement(item: token, target: .on(item.token)))
    }

    /// The item starts the game inside a container.
    ///
    /// A holder that is not declared a `container` is a fatal bootstrap
    /// diagnostic, and so is a chain of placements that closes a loop —
    /// including an item placed inside itself.
    ///
    /// - Parameter item: the container the item begins in.
    /// - Returns: the map entry declaring the start.
    public func starts(inside item: Item) -> MapEntry {
        MapEntry(kind: .placement(item: token, target: .inside(item.token)))
    }

    /// The item starts the game worn by the player. The bootstrap warns if the
    /// item is not ``wearable``: the initial state would be possible only at
    /// bootstrap and the player could not remove or restore it.
    public var startsWorn: MapEntry {
        MapEntry(kind: .placement(item: token, target: .worn))
    }

    /// The item starts the game in the player's hands.
    public var startsHeld: MapEntry {
        MapEntry(kind: .placement(item: token, target: .held))
    }

    /// The item is locked and unlocked with the given key.
    ///
    /// The entry itself makes the item lockable — there is no separate trait
    /// to declare — and it starts locked unless it also declares
    /// `startsUnlocked`. The key is an ordinary property access, so renaming
    /// the key is compiler-checked; a key that is not a stored property is a
    /// fatal bootstrap diagnostic, and two `lockedBy` entries for one item
    /// likewise.
    ///
    /// - Parameter key: the item that locks and unlocks this one.
    /// - Returns: the map entry declaring the lock/key relationship.
    public func lockedBy(_ key: Item) -> MapEntry {
        MapEntry(kind: .lockKey(item: token, key: key.token))
    }

    /// The item starts the game in an actor's inventory.
    ///
    /// - Parameter actor: the actor holding the item at the start.
    /// - Returns: the map entry declaring the start.
    public func starts(heldBy actor: Actor) -> MapEntry {
        MapEntry(kind: .placement(item: token, target: .heldBy(actor.token)))
    }

    // MARK: - Rule factories

    /// Runs before the default action when the named intents target this item.
    ///
    /// - Parameters:
    ///   - intents: the intents this rule reacts to.
    ///   - body: the rule body.
    /// - Returns: the assembled rule.
    public func before(
        _ intents: Intent...,
        perform body: @escaping @Sendable () throws -> Void
    ) -> Rule {
        Rule(scope: .item(token), phase: .before, intents: Set(intents), body: body)
    }

    /// Runs after the default action when the named intents succeeded against
    /// this item.
    ///
    /// - Parameters:
    ///   - intents: the intents this rule reacts to.
    ///   - body: the rule body.
    /// - Returns: the assembled rule.
    public func after(
        _ intents: Intent...,
        perform body: @escaping @Sendable () throws -> Void
    ) -> Rule {
        Rule(scope: .item(token), phase: .after, intents: Set(intents), body: body)
    }

    /// A live description recomputed every time the item is described, so it
    /// can react to world state — a `@Global`, another entity, a count:
    ///
    /// ```swift
    /// hook.describe { hook.holds(cloak) ? Prose.hookWithCloak : Prose.hookBare }
    /// ```
    ///
    /// Two texts on one of the item's **own** Bools want no rule: that is
    /// ``description(when:_:otherwise:)-vsee`` in the trait block, which the
    /// bootstrap can check. Declared in a `rules` block. A runtime override
    /// (`item.description = "…"`) still wins over it; a static
    /// `description(…)` trait on the same item, or a second `describe` rule
    /// for it, is a fatal bootstrap diagnostic.
    ///
    /// - Parameter body: the closure recomputing the description on each read.
    /// - Returns: the assembled describe rule.
    public func describe(_ body: @escaping @Sendable () -> String) -> Rule {
        Rule(scope: .item(token), phase: .describe, intents: [], body: {}, describeBody: body)
    }

    /// A live standing-presence line, recomputed every time the room is
    /// described — the dynamic form of the ``firstSight(_:)`` trait:
    ///
    /// ```swift
    /// bench.presence { blastHappened ? Prose.benchBurnt : Prose.benchWhole }
    /// ```
    ///
    /// Two lines on one of the item's **own** Bools want no rule: that is
    /// ``firstSight(when:_:otherwise:)-4m9f`` in the trait block.
    ///
    /// On an item this is the paragraph shown until the player touches it — in
    /// place of whichever stock listing sentence the room would otherwise have
    /// printed, including *"In the X is a Y."* for something one level down
    /// inside a container. On an ``Actor`` it is the presence line shown on
    /// every look. Declared in a `rules` block. A static `firstSight(…)` trait
    /// on the same entity, or a second `presence` rule for it, is a fatal
    /// bootstrap diagnostic.
    ///
    /// One level is as deep as the room listing goes, so this rule on an item
    /// the map buries two levels down has nowhere to print. The bootstrap warns
    /// about that rather than letting a live-looking rule stay silent.
    ///
    /// - Parameter body: the closure recomputing the line on each read.
    /// - Returns: the assembled presence rule.
    public func presence(_ body: @escaping @Sendable () -> String) -> Rule {
        Rule(scope: .item(token), phase: .presence, intents: [], body: {}, describeBody: body)
    }

    /// Whether the player can put a hand on this from where they are standing —
    /// asked by the engine on top of containment, wherever a verb needs to
    /// *touch* the thing:
    ///
    /// ```swift
    /// card.reach(otherwise: "The card is squares away from you, across the sand.") {
    ///     grid.playerSquare == grid.cardSquare
    /// }
    /// ```
    ///
    /// Containment is room-granular: a thing lying in one square of a floor the
    /// map models as a single room is "in the room" from every square, and so
    /// reachable from every square. This is where a game says otherwise, once,
    /// instead of guarding `take`, `open` and `put in` one verb at a time.
    ///
    /// It narrows reach and nothing else. The item stays **visible** — the
    /// player can still name it, examine it and read about it in the room
    /// description — which is what makes `take` answer "it's across the sand"
    /// rather than "you can't see any such thing".
    ///
    /// Two things the engine settles so the closure doesn't have to. What the
    /// asker **carries** passes without the closure being asked — in their
    /// hands, or on or inside something they are carrying, to any depth — so a
    /// rule keyed to a square can't stop the player opening a box they are
    /// carrying, or taking the card out of it. And the rule is
    /// consulted **before any `before` rule runs**, so an item's own rules never
    /// fire for something out of reach.
    ///
    /// Declared in a `rules` block; a second `reach` rule for the same entity is
    /// a fatal bootstrap diagnostic. Locations don't take one.
    ///
    /// - Parameters:
    ///   - refusal: the line shown when the closure says no. Defaults to the
    ///     stock ``GameText/cantReach``.
    ///   - body: the closure answering "can they touch it from here".
    /// - Returns: the assembled reach rule.
    public func reach(
        otherwise refusal: String? = nil,
        _ body: @escaping @Sendable () -> Bool
    ) -> Rule {
        Rule(
            scope: .item(token), phase: .reach, intents: [], body: {},
            reachRule: Reach.Rule(allows: body, refusal: refusal))
    }
}

/// What a containment cycle costs, in the clause every trap about one says.
///
/// The traps say it because neither symptom names its cause where the author
/// meets it: `WorldState.room(of:)` answers nil for an item whose chain of
/// parents loops, and `isConsistent(with:)` rejects the graph a save carries.
private let containmentCycleCost = """
    the items in one belong to no room, so they drop out of scope, and a save \
    taken afterwards fails to restore
    """

/// The whole complaint, for a ``Item/replace(with:)`` whose replacement would
/// inherit a placement somewhere under itself.
///
/// It is not ``HolderTrait/cycleDiagnostic(moving:under:)``: the author named
/// no target here, only the item being replaced, so the sentence that helps is
/// the one written in those terms.
///
/// - Parameters:
///   - replaced: the item leaving play, whose placement was to carry across.
///   - other: the replacement that would have taken it.
/// - Returns: the message to trap with.
private func replacementCycleDiagnostic(
    replacing replaced: EntityID, with other: EntityID
) -> String {
    """
    Gnusto: replace(with:) cannot put "\(other)" where "\(replaced)" is, because \
    "\(replaced)" sits somewhere under "\(other)" — the replacement would land under \
    itself. That is a containment cycle, and \(containmentCycleCost). Move "\(replaced)" \
    out from under "\(other)" first, or replace it with a different item.
    """
}

/// The trait a placement target has to carry, and the whole sentence the trap
/// says about it.
///
/// ``Item/move(inside:)`` and ``Item/move(onto:)`` free-handed one sentence at
/// two sites, and neither said what to do about it. Handing the helper a noun
/// and an advice string would only move the free-handing to the call site,
/// where the two can still contradict each other — so every part of the message
/// derives from the case instead, and there is no argument left to get wrong.
///
/// Bootstrap validates declared `.heldBy` placements; this helper gives the
/// equivalent runtime placement its own answer too. A version beside
/// ``Placement`` could serve both paths, but that is wider than this local
/// runtime validation.
enum HolderTrait: String {
    case container
    case surface
    case actor

    /// Whether the target carries the trait.
    func isCarried(by definition: ItemDefinition) -> Bool {
        switch self {
        case .container: definition.isContainer
        case .surface: definition.isSurface
        case .actor: definition.isActor
        }
    }

    /// The helper that places something this way, quoted back in the trap. Not
    /// `#function` at the call site: these name each *other* in the advice
    /// below, and only one of the two is the one being called.
    var function: String {
        switch self {
        case .container: "move(inside:)"
        case .surface: "move(onto:)"
        case .actor: "move(heldBy:)"
        }
    }

    /// What to do instead — the half that turns the trap into a fix.
    var advice: String {
        switch self {
        case .container:
            "declare it `container`, or `move(onto:)` for a surface"
        case .surface:
            "declare it `surface`, or `move(inside:)` for a container"
        case .actor:
            "pass an Actor, or use `move(inside:)` for a container or `move(onto:)` for a surface"
        }
    }

    /// Where the placement puts the moved item, for the cycle complaint.
    var destination: String {
        switch self {
        case .container: "inside"
        case .surface: "onto"
        case .actor: "into the hands of"
        }
    }

    /// The whole complaint, for a target the move would close a containment
    /// cycle through.
    ///
    /// The two arms are the two mistakes, and each says only its own: a thing
    /// placed under itself, and a thing placed under something it already
    /// holds. The first has no "take it out first" to offer, so it does not
    /// offer one.
    ///
    /// - Parameters:
    ///   - moved: the item being placed.
    ///   - target: the target it was to be placed under.
    /// - Returns: the message to trap with.
    func cycleDiagnostic(moving moved: EntityID, under target: EntityID) -> String {
        guard moved != target else {
            return """
                Gnusto: \(function) cannot move "\(moved)" \(destination) itself. That is \
                a containment cycle of one, and \(containmentCycleCost). Place it under \
                a different item.
                """
        }
        return """
            Gnusto: \(function) cannot move "\(moved)" \(destination) "\(target)", because \
            "\(target)" already sits somewhere under "\(moved)". The move would build a \
            containment cycle, and \(containmentCycleCost). Move "\(target)" out from \
            under "\(moved)" first, or place a different item.
            """
    }

    /// The whole complaint, for a target that does not carry the trait.
    ///
    /// - Parameter id: the target that was handed in.
    /// - Returns: the message to trap with.
    func diagnostic(for id: EntityID) -> String {
        switch self {
        case .actor:
            return """
                Gnusto: \(function) target "\(id)" is not an actor. To hand an item to someone, \(advice).
                """
        case .container:
            return """
                Gnusto: \(function) target "\(id)" is not a container. To put something inside it, \(advice).
                """
        case .surface:
            return """
                Gnusto: \(function) target "\(id)" is not a surface. To put something on it, \(advice).
                """
        }
    }
}
