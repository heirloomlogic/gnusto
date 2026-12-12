/// Where an item currently is.
public enum Placement: Hashable, Sendable, Codable {
    case room(EntityID)
    /// Carried by the entity with this ID — the player today; an NPC once
    /// characters gain inventories of their own.
    case heldBy(EntityID)
    case on(EntityID)
    case inside(EntityID)
    /// Offstage — declared but not yet in play.
    case nowhere
}

/// Whether the game is in progress or how it ended.
public enum GameStatus: Hashable, Sendable, Codable {
    case playing
    case won
    case lost
    case quit
    /// The player has died. Over, but not final: the world's time has
    /// stopped, yet the program keeps reading — the death prompt offers
    /// RESTART / RESTORE / UNDO / QUIT.
    case dead

    /// Whether the program should stop reading input. `dead` is deliberately
    /// not final — the death prompt is still a conversation.
    var isFinal: Bool {
        self == .won || self == .lost || self == .quit
    }
}

/// Everything that changes during play, as a single value.
///
/// The immutable side of the world (names, descriptions, exits, rules,
/// vocabulary) lives in `GameDefinition`. Because `WorldState` is one
/// `Codable` value, save/restore *is* a serialization call — see `SaveFile`.
struct WorldState: Sendable, Codable {
    /// Where every item is. Written only through `place(_:_:)`, the one funnel
    /// that also invalidates `containmentCache`; the `private(set)` makes the
    /// compiler reject any write that would skip that funnel.
    private(set) var placements: [EntityID: Placement] = [:]
    /// The room the player is standing in. Written only through
    /// `setPlayerLocation(walkingTo:)` and `setPlayerLocation(placingAt:)`, the
    /// two funnels that also settle the boarding; the `private(set)` makes the
    /// compiler reject any write that would skip them.
    ///
    /// Turn-scoped code calls `Scratch.walkPlayer(to:)` and
    /// `Scratch.teleportPlayer(to:)` instead, which call through to these and
    /// also record the occupancy. They hold those two names on purpose: a
    /// `$0.state.walkPlayer(…)` inside a turn would skip the tally silently, so
    /// the spelling that would skip it does not exist.
    private(set) var playerLocation: EntityID
    var litRooms: Set<EntityID> = []
    /// `lightSource` items that are currently lit. Only light sources ever
    /// appear here; the `Item.isLit` setter and Bootstrap both guard on the
    /// trait.
    var litItems: Set<EntityID> = []
    var wornItems: Set<EntityID> = []
    /// Openable containers that are currently open. A container without the
    /// `openable` trait is always open and never appears here.
    var openItems: Set<EntityID> = []
    /// Lockable items that are currently locked.
    var lockedItems: Set<EntityID> = []
    /// Hidden items that have been revealed and are now perceivable normally.
    var revealedItems: Set<EntityID> = []
    /// Actors who are out cold. The engine branches on nothing here — see
    /// `Actor.isUnconscious` for why one condition is stored anyway.
    var unconsciousActors: Set<EntityID> = []
    /// What "it" currently refers to: the last direct object the player
    /// named (naming binds, even when the action then refuses).
    var pronounIt: EntityID?
    /// What "them" currently refers to: the group the last multi-object
    /// command expanded to, or the one `plural` thing the player last named
    /// — the stairs, the gloves. One slot for both, because the word does not
    /// distinguish them and the thing named last is the thing meant; a *count*
    /// of one is what makes the word a noun phrase rather than a group marker,
    /// and `StandardParser.Scope.soleThem` is where that is read.
    var pronounThem: [EntityID] = []
    /// What "him" currently refers to: the last person declared `pronoun(.he)`
    /// the player named, from any slot that named one — the object, the
    /// recipient, or the person addressed — because all three are ways of
    /// referring to somebody, where "it" is bound from the direct object alone.
    /// What the *parser* is handed is one step past this; see
    /// `GameWorld.referent(of:in:)`.
    var pronounHim: EntityID?
    /// What "her" currently refers to, on the same terms as ``pronounHim``.
    var pronounHer: EntityID?
    /// The last command the player ran, as the parser saw it: tokenized, with
    /// filler already dropped and a clarifying answer already spliced in.
    /// AGAIN re-parses it.
    ///
    /// Tokens rather than the raw line, because the line is not always what
    /// ran: `take lantern` answered with `brass` runs `take brass lantern`,
    /// and that is the command AGAIN owes the player. Re-parsed rather than
    /// re-performed, so the words are read against the room as it stands now
    /// — `take it` repeated is about whatever "it" means this turn.
    ///
    /// World memory, and stored here for that reason: it rides in the save
    /// file, and UNDO rolls it back with the turn that set it, so AGAIN after
    /// an UNDO repeats the command before the one that was undone. Nothing
    /// engine-level is ever recorded (see `GameWorld.run`), which is what
    /// makes AGAIN unable to reach itself.
    var lastCommand: [String] = []
    /// The `enterable` the player has boarded, or nil on foot. The player
    /// still never appears in `placements`; `playerLocation` stays the room.
    ///
    /// This is the answer, not a claim to be re-checked: `strandIfSeparated()`
    /// clears it at the instant the player and the vehicle stop sharing a room.
    /// <doc:ActorsAndVehicles> states the rule the author sees.
    private(set) var playerVehicle: EntityID?
    var score = 0
    var moves = 0
    var touched: Set<EntityID> = []
    var visited: Set<EntityID> = []
    /// The actors the player has laid eyes on. Sampled once per turn in
    /// `GameWorld.commit` and never cleared within a timeline — though it is
    /// saved state like any other, so UNDO and RESTORE roll it back with
    /// everything else, and the next turn's sampling re-adds whoever is still
    /// in the room.
    ///
    /// This is what bounds the two naming reaches that are not visibility —
    /// FOLLOW's quarry and an order-taker's name — so that a person two
    /// hundred rooms away, whom the story has not introduced, cannot be
    /// followed or shouted at. See `Visibility.actorsElsewhere`.
    var metActors: Set<EntityID> = []
    var descriptionOverrides: [EntityID: String] = [:]
    var globals: [EntityID: StateValue] = [:]
    /// Running fuses: name → end-of-turn ticks left before firing. Names
    /// re-bind to the declared `TimedEvent` bodies; the closures themselves
    /// are code, not data, and never serialize.
    var activeFuses: [String: Int] = [:]
    /// Names of the daemons currently running each turn.
    var activeDaemons: Set<String> = []
    var status: GameStatus = .playing
    /// The random stream's position. Part of the saved state, so a restored
    /// game replays the exact same randomness it would have had.
    var rngState: UInt64 = 0

    /// The lazily built containment index for the current `placements`, or nil
    /// when it must be rebuilt. Pure derived data — never serialized (see
    /// `CodingKeys`) — and dropped by every `place(_:_:)`.
    private var containmentCache: ContainmentIndex?

    /// Every stored property except `containmentCache`, which is derived and
    /// must stay out of the save format. The cases carry their exact property
    /// names, so the encoded JSON matches the pre-index format key for key;
    /// the sole omission is the cache.
    ///
    /// The one difference from what the synthesized coder wrote: a nil
    /// ``pronounIt`` or ``playerVehicle`` is now an explicit `null` rather than
    /// an absent key. That is deliberate and is what ``init(from:)`` rests on —
    /// absence has to mean exactly one thing, "this save predates the
    /// property", and a coder that also omitted nils would make it mean two.
    /// Saves written either way still read, since `decodeIfPresent` answers nil
    /// to both.
    ///
    /// `CaseIterable` and internal rather than private so `SaveFormatTests` can
    /// ask the two questions a hand-written coder cannot answer for itself:
    /// that every key is encoded, and that every stored property has a key.
    enum CodingKeys: String, CodingKey, CaseIterable {
        case placements
        case playerLocation
        case litRooms
        case litItems
        case wornItems
        case openItems
        case lockedItems
        case revealedItems
        case unconsciousActors
        case pronounIt
        case pronounThem
        case pronounHim
        case pronounHer
        case lastCommand
        case playerVehicle
        case score
        case moves
        case touched
        case visited
        case metActors
        case descriptionOverrides
        case globals
        case activeFuses
        case activeDaemons
        case status
        case rngState
    }

    /// Decodes a save written by *any* build whose format this one still reads.
    ///
    /// Hand-written for one reason: the synthesized `init(from:)` makes every
    /// key required, so the day a property was added, every save already on
    /// disk began throwing `keyNotFound` and the player was told "Restore
    /// failed." — indistinguishable from a corrupt file. Two properties went in
    /// that way before anyone noticed (#396).
    ///
    /// The rule, and it is the whole design: **a property with a declared
    /// default is a property an old save may omit.** Absence means the save
    /// predates the property, and the default is what that build would have
    /// behaved as. ``playerLocation`` is the one property with no default —
    /// there is no answer to "where is the player" to fall back on — so its
    /// absence is corruption rather than age, and it stays required.
    ///
    /// Adding a property therefore costs three lines (a ``CodingKeys`` case,
    /// one here, one in ``encode(to:)``) and no format bump. Forgetting any of
    /// the three is caught by `SaveFormatTests`, which is the trade that makes
    /// hand-writing this safe: the synthesized coder could not read an old
    /// save, but it also could not silently drop a property, and those tests
    /// buy that second guarantee back. It takes three of them to do it, one
    /// per line — and the third is the one that is easy not to think of.
    /// `theEncodedKeysAreExactlyTheCodingKeys` and
    /// `everyStoredPropertyHasACodingKey` are structural, and between them they
    /// prove only that every property has a key and every key is written. A
    /// property that has both and is never *read* here compiles cleanly — a
    /// stored property with a default is already initialized, so a hand-written
    /// `init` is under no obligation to assign it — and then resets to that
    /// default on every restore, with both structural tests green.
    /// `everyPropertySurvivesARoundTrip` is what hears that one: it sets every
    /// property to a value a fresh state doesn't hold, round-trips through
    /// JSON, and compares child by child over `Mirror`, so a property added
    /// later and left out of this list fails without anyone having to
    /// remember it.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // The fallbacks are read off a fresh state rather than written out
        // again here, so "what an absent key means" and "what the property is
        // declared as" cannot drift apart — the property declaration stays the
        // single place either is stated.
        let fresh = WorldState(
            playerLocation: try container.decode(EntityID.self, forKey: .playerLocation))

        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) throws -> T {
            try container.decodeIfPresent(T.self, forKey: key) ?? fallback
        }

        placements = try value(.placements, fresh.placements)
        playerLocation = fresh.playerLocation
        litRooms = try value(.litRooms, fresh.litRooms)
        litItems = try value(.litItems, fresh.litItems)
        wornItems = try value(.wornItems, fresh.wornItems)
        openItems = try value(.openItems, fresh.openItems)
        lockedItems = try value(.lockedItems, fresh.lockedItems)
        revealedItems = try value(.revealedItems, fresh.revealedItems)
        unconsciousActors = try value(.unconsciousActors, fresh.unconsciousActors)
        pronounIt = try container.decodeIfPresent(EntityID.self, forKey: .pronounIt)
        pronounThem = try value(.pronounThem, fresh.pronounThem)
        pronounHim = try container.decodeIfPresent(EntityID.self, forKey: .pronounHim)
        pronounHer = try container.decodeIfPresent(EntityID.self, forKey: .pronounHer)
        lastCommand = try value(.lastCommand, fresh.lastCommand)
        playerVehicle = try container.decodeIfPresent(EntityID.self, forKey: .playerVehicle)
        score = try value(.score, fresh.score)
        moves = try value(.moves, fresh.moves)
        touched = try value(.touched, fresh.touched)
        visited = try value(.visited, fresh.visited)
        metActors = try value(.metActors, fresh.metActors)
        descriptionOverrides = try value(.descriptionOverrides, fresh.descriptionOverrides)
        globals = try value(.globals, fresh.globals)
        activeFuses = try value(.activeFuses, fresh.activeFuses)
        activeDaemons = try value(.activeDaemons, fresh.activeDaemons)
        status = try value(.status, fresh.status)
        rngState = try value(.rngState, fresh.rngState)
    }

    /// Writes every key, always.
    ///
    /// Spelled out rather than synthesized so that it and ``init(from:)`` are
    /// the same list in the same order, and a property added to one but not the
    /// other is a line a reader can see missing. Nothing here is conditional:
    /// omitting a default-valued key would shrink the file at the cost of
    /// making "absent" mean two different things, and the decoder above rests
    /// on it meaning exactly one.
    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(placements, forKey: .placements)
        try container.encode(playerLocation, forKey: .playerLocation)
        try container.encode(litRooms, forKey: .litRooms)
        try container.encode(litItems, forKey: .litItems)
        try container.encode(wornItems, forKey: .wornItems)
        try container.encode(openItems, forKey: .openItems)
        try container.encode(lockedItems, forKey: .lockedItems)
        try container.encode(revealedItems, forKey: .revealedItems)
        try container.encode(unconsciousActors, forKey: .unconsciousActors)
        try container.encode(pronounIt, forKey: .pronounIt)
        try container.encode(pronounThem, forKey: .pronounThem)
        try container.encode(pronounHim, forKey: .pronounHim)
        try container.encode(pronounHer, forKey: .pronounHer)
        try container.encode(lastCommand, forKey: .lastCommand)
        try container.encode(playerVehicle, forKey: .playerVehicle)
        try container.encode(score, forKey: .score)
        try container.encode(moves, forKey: .moves)
        try container.encode(touched, forKey: .touched)
        try container.encode(visited, forKey: .visited)
        try container.encode(metActors, forKey: .metActors)
        try container.encode(descriptionOverrides, forKey: .descriptionOverrides)
        try container.encode(globals, forKey: .globals)
        try container.encode(activeFuses, forKey: .activeFuses)
        try container.encode(activeDaemons, forKey: .activeDaemons)
        try container.encode(status, forKey: .status)
        try container.encode(rngState, forKey: .rngState)
    }
}

extension WorldState {
    /// A fresh state placing the player and every item. The one entry point
    /// that seeds `placements`, since the property is otherwise `private(set)`;
    /// Bootstrap uses it after assembling the starting map.
    ///
    /// - Parameters:
    ///   - playerLocation: the room the player starts in.
    ///   - placements: the starting item-to-placement map.
    init(playerLocation: EntityID, placements: [EntityID: Placement] = [:]) {
        self.playerLocation = playerLocation
        self.placements = placements
    }

    /// Sets an item's placement — the one write funnel for `placements`.
    /// Invalidating the cache here, and nowhere else, is what lets every reader
    /// trust `containment()`.
    ///
    /// `wornItems` marks what the player is wearing, so a placement anywhere
    /// but the player's hands takes the mark off. Clearing it here rather than
    /// in each mover is what reaches a rule's `move`, `scatterInventory` and a
    /// thief's lift alike (issue #604).
    ///
    /// - Parameters:
    ///   - id: the item to move.
    ///   - placement: where it now is.
    mutating func place(_ id: EntityID, _ placement: Placement) {
        placements[id] = placement
        containmentCache = nil
        if placement != .heldBy(.player) {
            wornItems.remove(id)
        }
        if id == playerVehicle, placement != .room(playerLocation) {
            disembark()
        } else {
            strandIfSeparated()
        }
    }

    /// Takes the worn mark off anything the player is not holding — what
    /// `place` does for one item, done for all of them.
    ///
    /// Internal for the same reason as `strandIfSeparated()`: decoding a save
    /// writes `wornItems` and `placements` without passing `place`, so
    /// `SaveFile.read` settles the marks once on the way in.
    mutating func unwearUnheld() {
        wornItems = wornItems.filter { placements[$0] == .heldBy(.player) }
    }

    /// The player walks into `room`, and a boarded vehicle rides along — cargo
    /// and all, since cargo placements (`.inside(vehicle)`) never mention the
    /// room. Both halves land before anything can look, so the pair is never
    /// observed apart and the boarding survives the move.
    ///
    /// - Parameter room: the room the player ends up in.
    mutating func setPlayerLocation(walkingTo room: EntityID) {
        playerLocation = room
        if let playerVehicle { place(playerVehicle, .room(room)) }
    }

    /// The player is put down in `room` without walking there. A boarded
    /// vehicle stays where it was, and the boarding goes with it.
    ///
    /// - Parameter room: the room the player ends up in.
    mutating func setPlayerLocation(placingAt room: EntityID) {
        playerLocation = room
        strandIfSeparated()
    }

    /// Records that the player has boarded `vehicle`. A vehicle whose
    /// containment chain reaches the player or a different room does not take, so
    /// the invariant holds on this writer too.
    mutating func board(_ vehicle: EntityID) {
        playerVehicle = vehicle
        strandIfSeparated()
    }

    /// Records that the player is back on foot.
    mutating func disembark() {
        playerVehicle = nil
    }

    /// Drops the boarding when the player and their vehicle no longer share a
    /// room — the vehicle sank, was towed off, was pocketed, or the player was
    /// teleported out of it.
    ///
    /// Run after every write that can separate the two, which is what makes the
    /// stranding permanent. Deciding it at read time instead looks the same
    /// while they are apart and silently re-boards the player the moment they
    /// converge again (issue #321).
    ///
    /// Internal rather than private because decoding a save is the one write
    /// that reaches these properties without passing a funnel — `SaveFile.read`
    /// settles the boarding once on the way in.
    mutating func strandIfSeparated() {
        guard let vehicle = playerVehicle,
            isPossession(vehicle, of: .player) || room(of: vehicle) != playerLocation
        else { return }
        disembark()
    }

    /// The containment index for the current `placements`, built on first use
    /// this turn and reused until the next `place(_:_:)`.
    ///
    /// - Returns: the cached (or freshly built) index.
    mutating func containment() -> ContainmentIndex {
        if let containmentCache { return containmentCache }
        let index = ContainmentIndex(placements: placements)
        containmentCache = index
        return index
    }

    /// Whether `id` is somewhere in `holder`'s possession — in their hands, or
    /// on or inside something they are carrying, to any depth. A placement walk
    /// UP from the item, so it costs the depth of the nesting and not the size
    /// of the world; cycle-guarded on the same grounds as `isConsistent`'s
    /// acyclicity check, since a corrupt save can present a cycle this walk
    /// must survive rather than trust.
    ///
    /// Not a scope question: an actor's possessions are his in the dark, in
    /// another room, and offstage. Backs ``Actor/possesses(_:)``.
    ///
    /// - Parameters:
    ///   - id: the item to trace upward.
    ///   - holder: the entity to look for on the way up.
    /// - Returns: true when `holder` carries `id`, however deeply.
    func isPossession(_ id: EntityID, of holder: EntityID) -> Bool {
        var current = id
        var visited: Set<EntityID> = []
        while visited.insert(current).inserted {
            switch placements[current] {
            case .heldBy(let carrier):
                if carrier == holder { return true }
                current = carrier
            case .on(let parent), .inside(let parent):
                current = parent
            case .room, .nowhere, nil:
                return false
            }
        }
        return false
    }

    /// Whether `id` sits anywhere under `holder` — on it, inside it, or in its
    /// hands, to any depth. What the `from` clause of `take X from Y` claims,
    /// and so what that command has to check.
    ///
    /// The same upward walk ``isPossession(_:of:)`` makes, with every kind of
    /// link counting rather than a pair of hands alone: it costs the depth of
    /// the nesting rather than the size of the holder's subtree, which for
    /// `take coin from troll` is one link against everything the troll has.
    /// Cycle-guarded on the same grounds, and a holder is never under itself.
    ///
    /// - Parameters:
    ///   - id: the item to trace upward.
    ///   - holder: the entity to look for on the way up.
    /// - Returns: true when `id` is somewhere below `holder`.
    func isUnder(_ id: EntityID, _ holder: EntityID) -> Bool {
        var current = id
        var visited: Set<EntityID> = []
        while visited.insert(current).inserted {
            switch placements[current] {
            case .heldBy(let parent), .on(let parent), .inside(let parent):
                if parent == holder { return true }
                current = parent
            case .room, .nowhere, nil:
                return false
            }
        }
        return false
    }

    /// Whether placing `id` under `holder` would close a containment cycle:
    /// `holder` is `id` itself, or already sits somewhere under it. What
    /// `put in`, `put on` and the `move` overloads that place one item under
    /// another all ask before they write the placement, since a cycle is a
    /// graph the walks up out of it never leave.
    ///
    /// It asks ``isUnder(_:_:)`` with the two swapped — is the holder already
    /// below the thing it is about to hold? — so every kind of link counts and
    /// it costs the depth of the nesting rather than the size of a subtree. The
    /// self case is the arm ``isUnder(_:_:)`` deliberately does not have.
    ///
    /// - Parameters:
    ///   - id: the item about to be placed.
    ///   - holder: the entity it is about to be placed under.
    /// - Returns: true when the placement would build a cycle.
    func placementWouldCycle(_ id: EntityID, under holder: EntityID) -> Bool {
        id == holder || isUnder(holder, id)
    }

    /// The room `id` is ultimately standing in — the same walk UP as
    /// `isPossession(_:of:)`, run to the top instead of looking for somebody on
    /// the way. A coin inside a sack on a table in the Hall answers Hall, so it
    /// costs the depth of the nesting rather than the size of the world, where
    /// the alternative every caller reached for was a scan of a hand-written
    /// room list. Cycle-guarded on the same grounds: a corrupt save can present
    /// a cycle this walk must survive rather than trust.
    ///
    /// `nil` once the chain runs offstage — the item itself is `.nowhere`, or
    /// the container it sits in is, or the hands holding it are. Backs
    /// ``Item/location`` and, through it, ``Actor/location``.
    ///
    /// Not `Visibility.standing(_:in:)`, which reads one link and answers nil
    /// for a held or contained observer. That one is about reach, and being
    /// carried through a room is not standing in it; this one is about where
    /// a thing physically ends up.
    ///
    /// - Parameter id: the entity to trace upward.
    /// - Returns: the enclosing room, or nil when nothing in the chain is in one.
    func room(of id: EntityID) -> EntityID? {
        var current = id
        var visited: Set<EntityID> = []
        while visited.insert(current).inserted {
            // The player is placed `.nowhere` and their room tracked
            // separately, so they are the one link the placement map cannot
            // answer for. Checked first, which covers both the player's own
            // item and anything in their hands.
            if current == .player { return playerLocation }
            switch placements[current] {
            case .room(let room):
                return room
            case .heldBy(let parent), .on(let parent), .inside(let parent):
                current = parent
            case .nowhere, nil:
                return nil
            }
        }
        return nil
    }
}

extension WorldState {
    /// How far from zero a whole number a save carries may stand.
    ///
    /// Every such number is one the engine, a library or a rule goes on doing
    /// arithmetic with after the restore, and Swift's `+` traps on overflow. So
    /// a file holding `Int.max` in `moves` restored cleanly and then killed the
    /// process on the next turn's increment, one turn after the player had been
    /// told the restore succeeded (#487). Bounding the value at the door
    /// answers every site that reads one of those scalars back, including
    /// sites in game code this engine will never see. It does not reach a
    /// number nested inside a `.data` global, which is the author's own
    /// `Codable` shape and is checked for shape alone.
    ///
    /// Ten to the twelfth, chosen from both sides:
    ///
    /// - `Int.max` is more than nine million times it, so the numbers a save
    ///   carries can be added together, and the sum scaled by a modest factor,
    ///   with room left above them. How much room a particular factor leaves
    ///   is the game's own question: a clock declared at a million minutes per
    ///   turn spends most of it.
    /// - The engine's own move counter cannot reach it in play, because a move
    ///   costs a turn. What a game puts in `score`, in an `Int` global or in a
    ///   fuse's count is the game's own arithmetic, and a game that writes a
    ///   number past the bound finds that save refused the next time it is
    ///   restored.
    ///
    /// It bounds what a save may *carry*, not what a rule may compute. A game
    /// that runs a number past this bound during play is never stopped
    /// mid-turn; its save is simply refused the next time it is restored.
    static let counterLimit = 1_000_000_000_000

    /// Whether `number` stands within ``counterLimit`` of zero.
    private static func isInRange(_ number: Int) -> Bool {
        (-counterLimit...counterLimit).contains(number)
    }

    /// Whether this state is referentially consistent with `definition` — every
    /// ID it names is declared, every trait-gated set holds only entities with
    /// the trait, the containment graph is acyclic, the scalar counters are in
    /// range, and the line AGAIN would repeat is one the parser would read. A
    /// restored save that fails any check is refused whole rather than
    /// silently repaired: a crafted or corrupt file must never reach the
    /// engine, where an unknown EntityID or a mistyped global would trap the
    /// process. Never mutates.
    ///
    /// "In range" means every whole number the file carries at top level —
    /// `moves`, `score`, each live fuse's count, and each `Int` global this
    /// build declares — lies
    /// within ``counterLimit`` of zero. A number nested inside a `.data`
    /// global is the author's own `Codable` shape and is checked for shape
    /// alone. `rngState` is accepted as-is: it is a bit pattern rather than a
    /// counter, and the generator's arithmetic wraps.
    ///
    /// - Parameter definition: the bootstrapped game to validate against.
    /// - Returns: `true` when every check passes; `false` on the first failure.
    func isConsistent(with definition: GameDefinition) -> Bool {
        let items = definition.items
        let locations = definition.locations

        func isItem(_ id: EntityID) -> Bool { items[id] != nil }
        func isLocation(_ id: EntityID) -> Bool { locations[id] != nil }
        func isEntity(_ id: EntityID) -> Bool { isItem(id) || isLocation(id) }

        // The player must stand in a declared room.
        guard isLocation(playerLocation) else { return false }

        // Every placement's key is a declared item, and its target resolves to
        // an entity of the right kind (surfaces hold, containers contain, actors
        // carry). The synthesized `.player` entity is always `.nowhere`.
        for (key, placement) in placements {
            guard isItem(key) else { return false }
            if key == .player {
                guard case .nowhere = placement else { return false }
                continue
            }
            switch placement {
            case .room(let id):
                guard isLocation(id) else { return false }
            case .heldBy(let id):
                guard let def = items[id], def.isActor else { return false }
            case .on(let id):
                guard let def = items[id], def.isSurface else { return false }
            case .inside(let id):
                guard let def = items[id], def.isContainer else { return false }
            case .nowhere:
                break
            }
        }

        // The containment graph must be acyclic: walking each item's parent
        // chain (on / inside / held-by another item) must terminate. Memoizing
        // verified-acyclic nodes keeps the whole pass linear in the number of
        // placed items.
        func parentItem(of placement: Placement) -> EntityID? {
            switch placement {
            case .on(let id), .inside(let id), .heldBy(let id): return id
            case .room, .nowhere: return nil
            }
        }
        var verifiedAcyclic: Set<EntityID> = []
        for start in placements.keys where !verifiedAcyclic.contains(start) {
            var seen: Set<EntityID> = [start]
            var current = start
            while let parent = placements[current].flatMap(parentItem),
                !verifiedAcyclic.contains(parent)
            {
                guard seen.insert(parent).inserted else { return false }
                current = parent
            }
            verifiedAcyclic.formUnion(seen)
        }

        // Trait-gated and existence sets: each holds only declared entities of
        // the required kind.
        guard litRooms.allSatisfy(isLocation) else { return false }
        guard litItems.allSatisfy({ items[$0]?.isLightSource == true }) else { return false }
        guard wornItems.allSatisfy({ items[$0]?.isWearable == true }) else { return false }
        guard openItems.allSatisfy({ items[$0]?.isOpenable == true }) else { return false }
        guard lockedItems.allSatisfy({ items[$0]?.isLockable == true }) else { return false }
        guard revealedItems.allSatisfy(isItem) else { return false }
        guard unconsciousActors.allSatisfy({ items[$0]?.isActor == true }) else { return false }
        guard visited.allSatisfy(isLocation) else { return false }
        guard touched.allSatisfy(isEntity) else { return false }
        guard metActors.allSatisfy({ items[$0]?.isActor == true }) else { return false }
        guard descriptionOverrides.keys.allSatisfy(isEntity) else { return false }

        // Pronouns name items; a boarded vehicle is an enterable item.
        // `pronounThem` holds at most one entry per declared item so a crafted
        // save cannot force unbounded repeated execution in `take them` / `drop them`.
        if let it = pronounIt, !isItem(it) { return false }
        guard pronounThem.count <= items.count,
            Set(pronounThem).count == pronounThem.count,
            pronounThem.allSatisfy(isItem)
        else { return false }
        if let him = pronounHim, !isItem(him) { return false }
        if let her = pronounHer, !isItem(her) { return false }
        if let vehicle = playerVehicle, items[vehicle]?.isEnterable != true { return false }

        // Every global this build still declares must hold a value a rule
        // could read back, asked by running the very unboxing `@Global` would
        // run — so a mistyped scalar *and* a struct whose `Codable` shape moved
        // are both refused here, at the prompt, rather than trapping mid-turn
        // on first read.
        //
        // A name this build no longer declares is dropped rather than refused —
        // see `SaveFile.reconcile(_:with:pristineState:declaredTimerNames:declaredLocations:)`,
        // which owns that policy for globals and timers alike.
        for (id, value) in globals {
            guard let global = definition.globals[id] else { continue }
            guard global.accepts(value) else { return false }
            // The magnitude the type check cannot ask about. A rule reads an
            // `Int` global and does arithmetic with it exactly as the engine
            // does with its own counters, so the same bound applies. The case
            // is read from the stored value rather than from the declared
            // type, so a global of some other type that boxes itself as an
            // `.int` — `GnustoClock`'s `TimeOfDay` does — is bounded too.
            if case .int(let number) = value, !Self.isInRange(number) { return false }
        }

        // Live fuses count down; a non-positive count would already have fired.
        guard activeFuses.values.allSatisfy({ $0 > 0 && Self.isInRange($0) }) else {
            return false
        }

        // A provenance check, not a cost one. `lastCommand` is recorded only
        // after a line parses (`GameWorld.run`), and the parser refuses a line
        // over `tokenLimit`, so this engine cannot have written a save that
        // holds a longer one — which makes a file claiming otherwise a crafted
        // file, and every other field in it suspect. That is the question this
        // whole function asks.
        //
        // It is *not* what keeps the AGAIN in #503 cheap: the parse entry does
        // that, and would answer an oversized line in microseconds even if this
        // guard were gone. What refusing the file buys is the array itself —
        // two million words would otherwise ride in the live state, and be
        // copied again by every UNDO snapshot, for the rest of the session.
        //
        // One consequence to know before lowering `tokenLimit`: the constant is
        // part of the save-compatibility surface from here on, so a save
        // written under a higher limit is refused whole by a build with a lower
        // one.
        guard lastCommand.count <= StandardParser.tokenLimit,
            lastCommand.reduce(0, { $0 + $1.utf8.count }) <= StandardParser.inputByteLimit
        else { return false }

        // A save is taken mid-play, with a move count that is non-negative and
        // small enough to go on counting. A score may be negative — a game can
        // take points away — so only its magnitude is asked about.
        guard status == .playing else { return false }
        guard moves >= 0, Self.isInRange(moves) else { return false }
        guard Self.isInRange(score) else { return false }

        return true
    }
}

extension StateValue {
    /// What the boxed value is, in the words the author declared it in.
    ///
    /// The half of a type-mismatch complaint that says what they *did* store,
    /// against the type they asked to read it as. The synthesized `description`
    /// would answer `int(5)`, which names the box rather than the declaration.
    var declaredTypeName: String {
        switch self {
        case .bool: "Bool"
        case .int: "Int"
        case .double: "Double"
        case .string: "String"
        // The type-erased case already carries `String(reflecting:)` of
        // whatever was boxed, which is the name the author wrote.
        case .data(let typeName, _): typeName
        }
    }

    /// The clause a trap uses for a value read as the wrong type.
    ///
    /// Two traps say this — `@Global`'s and ``TraitKey``'s — and one sentence
    /// written twice is how the timer traps lost half of theirs. Pure, so both
    /// wordings are pinned by the in-process tests over ``TraitKey`` rather than
    /// by a child process apiece.
    ///
    /// - Parameter wanted: the type the caller asked to read it as.
    /// - Returns: the clause, with no leading capital and no trailing stop.
    func cannotBeRead(as wanted: Any.Type) -> String {
        "is stored as \(declaredTypeName), which cannot be read as \(wanted)"
    }
}
