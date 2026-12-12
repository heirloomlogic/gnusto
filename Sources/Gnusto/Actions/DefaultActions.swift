/// The built-in behavior of each intent, running under the same frame and
/// with the same helpers as author rules — no privileged path.
enum DefaultActions {
    /// Runs the default action for a command: a game/bundle/plugin override if
    /// one is registered for this intent, else the engine's own answer — a core
    /// verb's handler, or a stub verb's line.
    ///
    /// Both tables are keyed by intent, which is the one dispatch mechanism
    /// ``CoreVerb`` and ``StubVerb`` were shaped to share. An engine-level core
    /// verb (UNDO and friends) never arrives here: `GameWorld.run` answers it
    /// before the pipeline starts.
    static func run(_ command: Command, frame: TurnFrame) throws {
        // An order stops here. Every default below — the engine's and the
        // game's alike — takes from the player's hands, walks the player's
        // legs, and reaches with the player's arm; running one for somebody
        // else is the "addressee field that ran the command as the player"
        // this whole design exists to avoid. So a character does what its
        // rules say it does, and nothing else, and an order nobody wrote a
        // rule for says so and costs nothing.
        if let actor = command.actor {
            throw TurnInterrupt.unhandled(
                message: frame.definition.text.doesNotKnowHow(actor.definiteNoun))
        }
        if let override = frame.definition.actionOverrides[command.intent] {
            switch override.kind {
            case .body(let body):
                // A closure is guarded by **its own** column and never by the
                // standard table's, so a closure reclaiming a built-in still
                // decides for itself: `MeleeCombat`'s `action(.attack)` gets
                // to answer for a fish behind glass, exactly as it did before
                // the column existed. The default is ``Reach/notNeeded``, so
                // the guard is opt-in and no shipped row tightened when this
                // spelling arrived. Stage 0 is not affected: a `reach { … }`
                // rule is settled from `reachRequirement(of:in:)`, which
                // prefers the table, so a row cannot switch one off.
                try requireReach(override.reach, for: command, frame: frame)
                try body()
            case .line(_, let render):
                // A line is the other bargain: it takes the stub path, name
                // and guards and all — which is the whole reason the spelling
                // exists — and its column is read back through
                // `reachRequirement(of:in:)` rather than out of the row, so a
                // line reclaiming a built-in cannot *loosen* the verb's
                // physics. `take` has to reach what it takes whoever writes
                // the sentence.
                try sayLine(
                    reach: reachRequirement(of: command.intent, in: frame.definition),
                    render, for: command, frame: frame)
            }
            return
        }
        if let handler = coresByIntent[command.intent]?.handler {
            try handler(command, frame)
        } else if let stub = stubsByIntent[command.intent] {
            // A stub verb: a word the parser knows with no mechanic behind it.
            try sayLine(reach: stub.reach, stub.line, for: command, frame: frame)
        } else {
            // Nothing claims this intent. The parser understood the sentence —
            // a row produced the intent or we would not be here — so this is
            // not `didntUnderstand`, and since nothing happened it costs what
            // nothing costs: `unhandled` makes the turn free.
            throw TurnInterrupt.unhandled(message: frame.definition.text.cantDoThat())
        }
    }

    // MARK: - Manipulation

    /// The refusal `take` owns for `item`, or `nil` when nothing `take` knows
    /// about stands in its way.
    ///
    /// Split out of ``take(_:frame:)`` so ``Burden`` can read the same ladder.
    /// The cap is a `world.before(.take)` rule, which is stage 1 and therefore
    /// ahead of everything here, and "no room in your hands" is the broadest
    /// answer `take` has — so wherever this returns a line, the cap holds its
    /// tongue and lets stage 4 print the specific one. One ladder read from
    /// two places, rather than two that drift apart.
    static func takeRefusal(for item: Item, frame: TurnFrame) -> String? {
        let id = item.id
        let text = frame.definition.text
        // People get the person-specific refusal, not scenery's — and the
        // player gets their own, since the stock line is about somebody else.
        if id == .player {
            return text.cantTakeSelf()
        }
        if frame.definition.items[id]?.isActor == true {
            return text.cantTakeActor(item.definiteNoun)
        }
        // The one default that could relocate the thing the player is
        // sitting in.
        let boarded = frame.with { $0.state.playerVehicle }
        if id == boarded {
            return text.notWhileInside(item.definiteNoun)
        }
        // `take X from Y` makes a claim about where X is, and the claim is
        // answered before the verb's complaints about picking the thing up: a
        // player who thinks the coin is the troll's is owed that correction
        // rather than "You already have that" from the coin in their own hand.
        // The three refusals above come first, because those are about what
        // was named rather than about whether it can be lifted. Anywhere under
        // the holder counts — on it, inside it, in its hands, to any depth —
        // because a coin in a box in the sack is in the sack. (#507)
        if let holder = frame.with({ $0.command?.indirectObject }) {
            // `holder.id` is read out here rather than inside the closure: an
            // item proxy reads the live frame, and asking it for anything from
            // inside `frame.with` re-enters the frame's own lock.
            let holderID = holder.id
            guard frame.with({ $0.state.isUnder(id, holderID) }) else {
                return text.notFoundThere(item.definiteNoun)
            }
        }
        if item.isHeld {
            return item.isWorn ? text.alreadyWearing() : text.alreadyHave()
        }
        guard frame.definition.items[id]?.isTakable == true else {
            return text.cantTake()
        }
        // The parser's scope is *visible* items, which also admits a closed
        // transparent container's contents (seen through the glass but not
        // touchable) — take needs the stricter reachable set to refuse those.
        // The item resolved, so it's visible: refuse with "can't reach", not
        // "can't see". Last of the ladder because it is the one entry that
        // walks the scope set and may consult a `reach { … }` rule.
        guard Visibility.isReachable(id, frame: frame) else {
            return text.cantReach(item.definiteNoun)
        }
        return nil
    }

    static func take(_ command: Command, frame: TurnFrame) throws {
        let item = try requireDirectObject(command)
        // Read outside the `frame.with { … }` below: a proxy resolves through
        // the frame, and the lock is not reentrant.
        let id = item.id
        if let refusal = takeRefusal(for: item, frame: frame) {
            try refuse(refusal)
        }
        frame.with { scratch in
            scratch.state.place(id, .heldBy(.player))
            scratch.state.touched.insert(id)
        }
        frame.say(frame.definition.text.taken())
    }

    static func drop(_ command: Command, frame: TurnFrame) throws {
        let item = try requireDirectObject(command)
        let id = item.id
        guard item.isHeld else {
            try refuse(frame.definition.text.notCarrying())
        }
        if item.isWorn {
            frame.say(frame.definition.text.firstTakingOff(item.definiteNoun))
        }
        frame.with { scratch in
            // Dropped while boarded in a cargo vehicle, things land in the
            // hull, not on the ground sliding past below. Capacity is not
            // enforced on this implicit path — `putIn` remains the gate.
            let vehicle = scratch.state.playerVehicle
            if let vehicle, frame.definition.items[vehicle]?.isContainer == true {
                scratch.state.place(id, .inside(vehicle))
            } else {
                scratch.state.place(id, .room(scratch.state.playerLocation))
            }
            scratch.state.touched.insert(id)
        }
        frame.say(frame.definition.text.dropped())
    }

    static func wear(_ command: Command, frame: TurnFrame) throws {
        let item = try requireDirectObject(command)
        if item.isWorn {
            try refuse(frame.definition.text.alreadyWearing())
        }
        guard item.isHeld else {
            try refuse(frame.definition.text.notHolding())
        }
        guard frame.definition.items[item.id]?.isWearable == true else {
            try refuse(frame.definition.text.cantWear())
        }
        let id = item.id
        frame.with { _ = $0.state.wornItems.insert(id) }
        frame.say(frame.definition.text.putOn(item.definiteNoun))
    }

    static func doff(_ command: Command, frame: TurnFrame) throws {
        let item = try requireDirectObject(command)
        guard item.isWorn else {
            try refuse(frame.definition.text.notWearing())
        }
        let id = item.id
        frame.with { _ = $0.state.wornItems.remove(id) }
        frame.say(frame.definition.text.takeOff(item.definiteNoun))
    }

    static func putOn(_ command: Command, frame: TurnFrame) throws {
        let item = try requireDirectObject(command)
        guard let surface = command.indirectObject else {
            try refuse(frame.definition.text.didntUnderstand())
        }
        guard item.isHeld else {
            try refuse(frame.definition.text.notHolding())
        }
        if item == surface {
            try refuse(frame.definition.text.cantPutOnItself())
        }
        guard frame.definition.items[surface.id]?.isSurface == true else {
            try refuse(frame.definition.text.cantPutOnThat())
        }
        guard Visibility.isReachable(surface.id, frame: frame) else {
            try refuse(frame.definition.text.cantReach(surface.definiteNoun))
        }
        let id = item.id
        let surfaceID = surface.id
        if frame.with({ $0.state.placementWouldCycle(id, under: surfaceID) }) {
            try refuse(frame.definition.text.cantPutOntoOwnContents(item.definiteNoun))
        }
        // Counted apart from whatever is inside the same item: a cabinet that
        // is both `container` and `surface` keeps two tallies.
        if let capacity = frame.definition.items[surfaceID]?.surfaceCapacity {
            let occupants = frame.with { scratch in
                scratch.state.containment().onSurface[surfaceID]?.count ?? 0
            }
            guard occupants < capacity else {
                try refuse(frame.definition.text.noRoom())
            }
        }
        if item.isWorn {
            frame.say(frame.definition.text.firstTakingOff(item.definiteNoun))
        }
        frame.with { scratch in
            scratch.state.place(id, .on(surfaceID))
            scratch.state.touched.insert(id)
        }
        frame.say(frame.definition.text.putItemOn(item.definiteNoun, surface.definiteNoun))
    }

    static func putIn(_ command: Command, frame: TurnFrame) throws {
        let item = try requireDirectObject(command)
        guard let container = command.indirectObject else {
            try refuse(frame.definition.text.didntUnderstand())
        }
        guard item.isHeld else {
            try refuse(frame.definition.text.notHolding())
        }
        if item == container {
            try refuse(frame.definition.text.cantPutInItself())
        }
        guard frame.definition.items[container.id]?.isContainer == true else {
            try refuse(frame.definition.text.cantPutInThat())
        }
        guard Visibility.isReachable(container.id, frame: frame) else {
            try refuse(frame.definition.text.cantReach(container.definiteNoun))
        }
        guard container.isOpen else {
            try refuse(frame.definition.text.closedContainer(container.definiteNoun))
        }
        let id = item.id
        let containerID = container.id
        if frame.with({ $0.state.placementWouldCycle(id, under: containerID) }) {
            try refuse(frame.definition.text.cantPutInsideOwnContents(item.definiteNoun))
        }
        if let capacity = frame.definition.items[containerID]?.capacity {
            let occupants = frame.with { scratch in
                scratch.state.containment().inContainer[containerID]?.count ?? 0
            }
            guard occupants < capacity else {
                try refuse(frame.definition.text.noRoom())
            }
        }
        if item.isWorn {
            frame.say(frame.definition.text.firstTakingOff(item.definiteNoun))
        }
        frame.with { scratch in
            scratch.state.place(id, .inside(containerID))
            scratch.state.touched.insert(id)
        }
        frame.say(frame.definition.text.putItemIn(item.definiteNoun, container.definiteNoun))
    }

    /// Names of the perceivable items directly inside `container`, sorted for
    /// stable listings — the one query behind both `open`'s reveal line and
    /// `lookIn`'s contents report.
    ///
    /// Perceivability is the whole filter, deliberately: a `scenery` fitting is
    /// named here even though `RoomDescriber` withholds its listing sentence.
    /// These two verbs enumerate what is inside a thing where a room composes
    /// prose about it, and that is the boundary `scenery` stops at — a container
    /// of nothing but fittings reports them rather than answering "empty". See
    /// ``scenery``, and `RoomDescriber.sayListing` for the other side.
    private static func perceivableContents(
        of container: EntityID, in scratch: inout Scratch, frame: TurnFrame
    ) -> [GameText.Noun] {
        (scratch.state.containment().inContainer[container] ?? [])
            .filter { Visibility.isPerceivable($0, definition: frame.definition, state: scratch.state) }
            .map { frame.indefiniteNoun(of: $0) }
    }

    static func open(_ command: Command, frame: TurnFrame) throws {
        let item = try requireDirectObject(command)
        let id = item.id
        guard frame.definition.items[id]?.isOpenable == true else {
            try refuse(frame.definition.text.cantOpenThat())
        }
        guard Visibility.isReachable(id, frame: frame) else {
            try refuse(frame.definition.text.cantReach(item.definiteNoun))
        }
        if item.isOpen {
            try refuse(frame.definition.text.alreadyOpen())
        }
        if item.isLocked {
            try refuse(frame.definition.text.locked(item.definiteNoun))
        }
        let definition = frame.definition
        let (wasDark, contents, isDarkNow) = frame.with { scratch -> (Bool, [GameText.Noun], Bool) in
            let wasDark = Visibility.isDark(
                at: scratch.state.playerLocation, definition: definition, state: scratch.state)
            scratch.state.openItems.insert(id)
            let contents = perceivableContents(of: id, in: &scratch, frame: frame)
            let isDarkNow = Visibility.isDark(
                at: scratch.state.playerLocation, definition: definition, state: scratch.state)
            return (wasDark, contents, isDarkNow)
        }
        if contents.isEmpty {
            frame.say(definition.text.opened())
        } else {
            // Labelled rather than positional: as closures these two took the
            // container *first*, and both slots are a `Noun`, so a silent
            // reversal is exactly what the compiler cannot catch.
            frame.say(
                definition.text.openingReveals(
                    .init(item: .list(contents), holder: item.definiteNoun)))
        }
        if wasDark && !isDarkNow {
            RoomDescriber.describeCurrentLocation(mode: .look, frame: frame)
        }
    }

    static func close(_ command: Command, frame: TurnFrame) throws {
        let item = try requireDirectObject(command)
        let id = item.id
        let definition = frame.definition
        guard definition.items[id]?.isOpenable == true else {
            try refuse(definition.text.cantCloseThat())
        }
        guard Visibility.isReachable(id, frame: frame) else {
            try refuse(definition.text.cantReach(item.definiteNoun))
        }
        guard item.isOpen else {
            try refuse(definition.text.alreadyClosed())
        }
        let (wasDark, isDarkNow) = frame.with { scratch -> (Bool, Bool) in
            let wasDark = Visibility.isDark(
                at: scratch.state.playerLocation, definition: definition, state: scratch.state)
            scratch.state.openItems.remove(id)
            let isDarkNow = Visibility.isDark(
                at: scratch.state.playerLocation, definition: definition, state: scratch.state)
            return (wasDark, isDarkNow)
        }
        frame.say(definition.text.closed())
        if !wasDark && isDarkNow {
            frame.sayOnceThisTurn(definition.text.nowDark())
        }
    }

    static func lock(_ command: Command, frame: TurnFrame) throws {
        try setLocked(command, frame: frame, to: true)
    }

    static func unlock(_ command: Command, frame: TurnFrame) throws {
        try setLocked(command, frame: frame, to: false)
    }

    /// Shared body of `lock`/`unlock`: the guards are identical, only the
    /// polarity, refusal texts, and set operation differ.
    private static func setLocked(_ command: Command, frame: TurnFrame, to locked: Bool) throws {
        let item = try requireDirectObject(command)
        guard let key = command.indirectObject else {
            try refuse(frame.definition.text.didntUnderstand())
        }
        let id = item.id
        guard frame.definition.items[id]?.isLockable == true else {
            try refuse(locked ? frame.definition.text.cantLockThat() : frame.definition.text.cantUnlockThat())
        }
        guard Visibility.isReachable(id, frame: frame) else {
            try refuse(frame.definition.text.cantReach(item.definiteNoun))
        }
        guard item.isLocked != locked else {
            try refuse(locked ? frame.definition.text.alreadyLocked() : frame.definition.text.alreadyUnlocked())
        }
        // Locking something that stands open. Asked of the `openable` trait as
        // well as the state, because `isOpen` answers true for a plain
        // container that has no lid to shut — and a lockable one of those is
        // locked shut in the fiction, not propped open. Ahead of the key
        // guards, since a door standing open is something the player can see
        // before they go through their pockets; behind the already-locked one,
        // because a thing authored open *and* locked is already locked and
        // telling the player to close it first would be a lie about a lock
        // that is already turned. Unlocking is unaffected: an open door is a
        // fine thing to unlock. Issue #445.
        if locked, frame.definition.items[id]?.isOpenable == true, item.isOpen {
            try refuse(frame.definition.text.cantLockOpen(item.definiteNoun))
        }
        guard key.isHeld else {
            try refuse(frame.definition.text.keyNotHeld(key.definiteNoun))
        }
        guard frame.definition.items[id]?.lockKey == key.id else {
            try refuse(frame.definition.text.wrongKey())
        }
        frame.with { scratch in
            if locked {
                _ = scratch.state.lockedItems.insert(id)
            } else {
                _ = scratch.state.lockedItems.remove(id)
            }
        }
        frame.say(locked ? frame.definition.text.lockedMessage() : frame.definition.text.unlockedMessage())
    }

    /// The ``Intent/lookIn`` spellings that ask *where a thing is* rather than
    /// *what is inside it*.
    ///
    /// Restated from the rows in `cores` rather than derived from them, because
    /// which of one intent's spellings mean *find* is a fact about English that
    /// no row carries. `CoreVerbTests.everyFindingPhraseIsARealLookInRow` ties
    /// the two together instead, so a row respelled there and not here fails
    /// rather than silently stopping finding anybody.
    static let findingPhrases: Set<String> = ["find", "look for", "search for"]

    static func lookIn(_ command: Command, frame: TurnFrame) throws {
        let item = try requireDirectObject(command)
        let id = item.id
        if id == .player {
            try refuse(frame.definition.text.cantSearchSelf())
        }
        // Reachability first: you cannot report on the inside of something you
        // can't put a hand into, whether or not it has one.
        guard Visibility.isReachable(id, frame: frame) else {
            try refuse(frame.definition.text.cantReach(item.definiteNoun))
        }
        if frame.definition.items[id]?.isActor == true {
            // FIND and LOOK FOR share this intent with SEARCH, and only here do
            // the two come apart: asking where somebody is has an answer, where
            // asking what is inside them does not. The row that matched is the
            // only thing that tells them apart, and `verbPhrase` is it.
            guard !findingPhrases.contains(command.verbPhrase) else {
                frame.say(frame.definition.text.actorIsRightHere(item.definiteNoun))
                return
            }
            try refuse(frame.definition.text.cantSearchActor(item.definiteNoun))
        }
        guard frame.definition.items[id]?.isContainer == true else {
            try refuse(frame.definition.text.nothingToSearch(item.definiteNoun))
        }
        if frame.definition.items[id]?.isOpenable == true, !item.isOpen,
            frame.definition.items[id]?.isTransparent != true
        {
            try refuse(frame.definition.text.closedContainer(item.definiteNoun))
        }
        let contents = frame.with { perceivableContents(of: id, in: &$0, frame: frame) }
        if contents.isEmpty {
            frame.say(frame.definition.text.emptyContainer(item.definiteNoun))
        } else {
            frame.say(
                frame.definition.text.inTheContainer(
                    .init(item: .list(contents), holder: item.definiteNoun)))
        }
    }

    static func push(_ command: Command, frame: TurnFrame) throws {
        let item = try requireDirectObject(command)
        guard Visibility.isReachable(item.id, frame: frame) else {
            try refuse(frame.definition.text.cantReach(item.definiteNoun))
        }
        frame.say(frame.definition.text.cantMoveThat())
    }

    // MARK: - Light

    static func turnOn(_ command: Command, frame: TurnFrame) throws {
        let item = try requireDirectObject(command)
        let id = item.id
        let definition = frame.definition
        guard definition.items[id]?.isLightSource == true else {
            try refuse(definition.text.cantTurnOnThat())
        }
        guard Visibility.isReachable(id, frame: frame) else {
            try refuse(definition.text.cantReach(item.definiteNoun))
        }
        if item.isLit {
            try refuse(definition.text.alreadyOn())
        }
        // Capture darkness before the light changes: lighting up a dark room
        // is the classic "the room is revealed" moment and earns a full
        // description in the same turn.
        let wasDark = frame.with {
            Visibility.isDark(
                at: $0.state.playerLocation, definition: definition, state: $0.state)
        }
        frame.with { scratch in
            scratch.state.litItems.insert(id)
            scratch.state.touched.insert(id)
        }
        frame.say(definition.text.nowOn(item.definiteNoun))
        let isDarkNow = frame.with {
            Visibility.isDark(
                at: $0.state.playerLocation, definition: definition, state: $0.state)
        }
        if wasDark && !isDarkNow {
            RoomDescriber.describeCurrentLocation(mode: .look, frame: frame)
        }
    }

    static func turnOff(_ command: Command, frame: TurnFrame) throws {
        let item = try requireDirectObject(command)
        let id = item.id
        let definition = frame.definition
        guard definition.items[id]?.isLightSource == true else {
            try refuse(definition.text.cantTurnOffThat())
        }
        guard Visibility.isReachable(id, frame: frame) else {
            try refuse(definition.text.cantReach(item.definiteNoun))
        }
        guard item.isLit else {
            try refuse(definition.text.alreadyOff())
        }
        frame.with { scratch in
            scratch.state.litItems.remove(id)
            scratch.state.touched.insert(id)
        }
        frame.say(definition.text.nowOff(item.definiteNoun))
        // Announce sudden darkness — the counterpart of the reveal above.
        let isDarkNow = frame.with {
            Visibility.isDark(
                at: $0.state.playerLocation, definition: definition, state: $0.state)
        }
        if isDarkNow {
            // Once per turn, for the same reason `RoomDescriber` says
            // `pitchBlack` that way: this is the other sentence a game may word
            // as its threat, on a turn the grue is about to speak too.
            frame.sayOnceThisTurn(definition.text.nowDark())
        }
    }

    // MARK: - Movement & perception

    static func go(_ command: Command, frame: TurnFrame) throws {
        guard let direction = command.direction else {
            try refuse(frame.definition.text.whichWay())
        }
        let here = frame.with { $0.state.playerLocation }
        try travel(direction, from: here, frame: frame)
    }

    /// The one place an exit is tested and taken, shared by GO and FOLLOW so a
    /// blocked, door or conditional exit can only ever behave one way.
    ///
    /// `aside` is printed by `enter` only once the exit has actually passed,
    /// so a refused FOLLOW never announces a pursuit it didn't make.
    /// `whereThereIsNoExit` is what a caller says in place of
    /// ``GameText/cantGoThatWay`` when the direction is the verb's own rather
    /// than the player's: EXIT on foot is a walk OUT, and reporting a compass
    /// direction nobody typed reads as a bug. Passing it here rather than
    /// testing the exit table at the call site keeps this the one place an exit
    /// is *known to exist* — a hidden door is no exit to `travel`, and would be
    /// one to anybody reading `definition.exits`.
    private static func travel(
        _ direction: Direction, from here: EntityID, frame: TurnFrame,
        announcing aside: String? = nil,
        whereThereIsNoExit noExit: String? = nil
    ) throws {
        switch frame.definition.exits[here]?[direction] {
        case nil:
            try refuse(noExit ?? frame.definition.text.cantGoThatWay())
        case .blocked(let message):
            try refuse(message)
        case .to(let destination):
            try enter(destination, frame: frame, direction: direction, announcing: aside)
        case .door(let destination, let doorID):
            // A hidden door isn't there yet: behave as if the exit doesn't
            // exist until it's revealed. Once revealed, a shut door refuses
            // with the locked line — the same one OPEN uses — when it's
            // locked, and with the closed line otherwise, so the player is
            // pointed at the actual obstacle rather than sent to OPEN it
            // first to learn it was locked. An open door passes regardless
            // of lock state.
            let (revealed, isOpen, isLocked) = frame.with { scratch -> (Bool, Bool, Bool) in
                (
                    Visibility.isPerceivable(doorID, definition: frame.definition, state: scratch.state),
                    Visibility.isOpen(doorID, definition: frame.definition, state: scratch.state),
                    scratch.state.lockedItems.contains(doorID)
                )
            }
            guard revealed else { try refuse(noExit ?? frame.definition.text.cantGoThatWay()) }
            // Rendered here rather than hoisted into the scratch block above:
            // walking through an open door is the commonest move in the game
            // and has no use for the name. `frame.definiteNoun(of:)` reads only
            // the immutable definition, so it needs no lock — unlike the proxy
            // spelling `item.definiteNoun`, which takes one and would hang.
            guard isOpen else {
                // An open door always passes, even a locked one: the engine's
                // own `lock` refuses to lock a door standing open
                // (`cantLockOpen`), but a game rule can still set `isLocked`
                // directly — Dungeon's grating lock does — so a door reaching
                // here open-and-locked is real, and the player can see it's
                // open. Speak the locked line only for a door that is shut.
                guard !isLocked else {
                    try refuse(frame.definition.text.locked(frame.definiteNoun(of: doorID)))
                }
                try refuse(frame.definition.text.closedContainer(frame.definiteNoun(of: doorID)))
            }
            try enter(destination, frame: frame, direction: direction, announcing: aside)
        case .conditional(let destination, let condition, let blocked):
            // Evaluate the gate inside the live frame so its closure sees the
            // current turn's state (globals, proxies) via `Ctx.current`.
            guard condition() else { try refuse(blocked) }
            try enter(destination, frame: frame, direction: direction, announcing: aside)
        case .dynamic(let destination, _):
            // Same reason as the conditional gate: the closure reads this
            // turn's state through `Ctx.current`. Nothing downstream checks
            // that the room it names has anything to do with `direction` —
            // which is what makes a non-Euclidean passage possible at all.
            try enter(destination(), frame: frame, direction: direction, announcing: aside)
        }
    }

    /// Moves the player into `destination`, runs its onEnter rules, and describes
    /// it if those rules leave the player there. A rule that moves onward owns
    /// the final room's description. Shared by every passable exit kind. A
    /// boarded vehicle rides along in the same mutation — and its cargo with it,
    /// since cargo placements (`.inside(vehicle)`) never mention the room.
    ///
    /// `aside` lands ahead of the onEnter rules and the room description,
    /// which is where a "(after the …)" note belongs.
    ///
    /// The one place the engine moves the player *as a walk*, so the
    /// author-facing ``enter(_:)`` delegates here rather than restating it —
    /// which is what keeps "walking in" one behaviour with two spellings.
    static func enter(
        _ destination: EntityID, frame: TurnFrame, direction: Direction? = nil,
        announcing aside: String? = nil
    ) throws {
        // The onEnter rules run from in here, so one of them calling `enter(_:)`
        // back on its own room recurses. Guarded rather than left to overflow
        // the stack: see `TurnFrame.nested(_:within:_:)`, issue #223.
        try frame.nested(.walk, within: destination) {
            if let aside { frame.say(aside) }
            frame.with { $0.walkPlayer(to: destination, direction: direction) }
            for rule in frame.definition.rules.locationOnEnter[destination] ?? [] {
                try rule.body()
            }
            if frame.with({
                $0.state.playerLocation == destination
                    && $0.describedAtOccupancyCount != $0.roomsOccupied.count
            }) {
                RoomDescriber.describeCurrentLocation(mode: .entry, frame: frame)
            }
        }
    }

    /// Goes after somebody who has left the room.
    ///
    /// The search is **one exit deep** — the first exit of *this* room whose
    /// destination is the room they are actually standing in. That is a fact
    /// about the world rather than a guess: a wider search would walk the
    /// player into rooms the quarry isn't in, chosen by a heuristic the author
    /// never wrote. A game that wants a longer pursuit buys it explicitly with
    /// `actor.before(.follow)`, which runs ahead of this.
    static func follow(_ command: Command, frame: TurnFrame) throws {
        let target = try requireDirectObject(command)
        let id = target.id
        let name = target.definiteNoun
        let definition = frame.definition
        if id == .player {
            try refuse(definition.text.cantFollowSelf())
        }
        guard definition.items[id]?.isActor == true else {
            try refuse(definition.text.cantFollowThat(name))
        }
        let (here, there) = frame.with { scratch -> (EntityID, EntityID?) in
            guard case .room(let room)? = scratch.state.placements[id] else {
                return (scratch.state.playerLocation, nil)
            }
            return (scratch.state.playerLocation, room)
        }
        // Offstage is not somewhere you can walk to, and neither is here.
        guard let there, there != here else {
            try refuse(definition.text.alreadyFollowing(name))
        }
        // Fixed compass order, so two exits onto one room never make the
        // answer depend on dictionary iteration. A `.blocked` exit carries no
        // destination and so can never match: the player is told they don't
        // know which way, which is the honest answer for a route the game has
        // declared isn't one.
        let exits = definition.exits[here] ?? [:]
        func match(_ direction: Direction, gatedOnly: Bool) -> Bool {
            switch exits[direction] {
            case .to(let destination):
                return !gatedOnly && destination == there
            case .door(let destination, let doorID):
                // A hidden door is not an exit yet, exactly as `go` sees it,
                // so a second real exit onto the same room can still win.
                return !gatedOnly && destination == there
                    && frame.with {
                        Visibility.isPerceivable(
                            doorID, definition: definition, state: $0.state)
                    }
            case .conditional(let destination, _, _):
                return gatedOnly && destination == there
            case .dynamic(let destination, _):
                // Second-class like a conditional, so an ordinary exit onto the
                // same room still wins. This is the one kind whose destination
                // has to be *run* to be compared — `&&` keeps that off the
                // ungated pass, and `travel` runs it again a moment later.
                return gatedOnly && destination() == there
            case .blocked, nil:
                return false
            }
        }
        // Ungated exits first. A conditional whose gate happens to be shut
        // must not shadow an open way to the same room — GO south would work,
        // so FOLLOW must not refuse in the north exit's words.
        let direction =
            Direction.allCases.first { match($0, gatedOnly: false) }
            ?? Direction.allCases.first { match($0, gatedOnly: true) }
        guard let direction else {
            try refuse(definition.text.lostThem(name))
        }
        // No pre-check that the chosen exit passes: a shut door answers FOLLOW
        // with "The yard door is closed." and a false conditional with its own
        // blocked message, which is exactly right, and free.
        try travel(
            direction, from: here, frame: frame,
            announcing: definition.text.following(name))
    }

    /// Says hello. The stock line is a placeholder an actor's own rules — or a
    /// conversation plugin — are expected to answer over.
    static func greet(_ command: Command, frame: TurnFrame) throws {
        let definition = frame.definition
        guard let target = command.directObject else {
            // The cast, not `isActor`: the player is a person, but "hello" in
            // an empty room is addressed to nobody, and they don't count as
            // company for themselves.
            let anybodyHere = frame.with { scratch in
                !Visibility.visibleItems(
                    at: scratch.state.playerLocation, definition: definition,
                    state: scratch.state, index: scratch.state.containment()
                ).isDisjoint(with: definition.castIDs)
            }
            try refuse(anybodyHere ? definition.text.greetsTheRoom() : definition.text.nobodyToGreet())
        }
        if target.id == .player {
            try refuse(definition.text.cantGreetSelf())
        }
        guard definition.items[target.id]?.isActor == true else {
            try refuse(definition.text.cantGreetThat(target.definiteNoun))
        }
        frame.say(definition.text.greets(target.definiteNoun))
    }

    /// ENTER, BOARD and GO THROUGH: one verb over a doorway and a vehicle, in
    /// `V-THROUGH`'s order — the door first.
    ///
    /// The order is only observable for an item that is somehow both, and there
    /// the door has to win: a door is *referenced* by an exit rather than placed
    /// in a room, so the vehicle path's "is it here" test refuses it anyway.
    /// Boarding such a thing by name was never possible; walking through it is.
    /// `DoorTests` pins that with an item that is both.
    static func board(_ command: Command, frame: TurnFrame) throws {
        let item = try requireDirectObject(command)
        let id = item.id
        let here = frame.with { $0.state.playerLocation }
        // A door names a direction rather than a destination, so going through
        // it is the same walk `go` makes — `travel` owns the shut, hidden and
        // locked answers, and there is one of each.
        if let direction = doorDirection(to: id, from: here, frame: frame) {
            return try travel(direction, from: here, frame: frame)
        }
        guard frame.definition.items[id]?.isEnterable == true else {
            try refuse(frame.definition.text.cantEnterThat(item.definiteNoun))
        }
        let (currentVehicle, carried) = frame.with {
            ($0.state.playerVehicle, $0.state.isPossession(id, of: .player))
        }
        if currentVehicle == id {
            try refuse(frame.definition.text.alreadyInVehicle(item.definiteNoun))
        }
        if let currentVehicle {
            try refuse(frame.definition.text.mustExitFirst(frame.definiteNoun(of: currentVehicle)))
        }
        if carried {
            try refuse(frame.definition.text.cantEnterCarried())
        }
        guard Visibility.isReachable(id, frame: frame) else {
            try refuse(frame.definition.text.cantReach(item.definiteNoun))
        }
        frame.with { scratch in
            scratch.state.board(id)
            scratch.state.touched.insert(id)
        }
        frame.say(frame.definition.text.boarded(item.definiteNoun))
    }

    /// The direction out of `here` whose exit is gated by `door`, or `nil` if
    /// none is.
    ///
    /// `Direction.allCases` rather than the room's exit dictionary, because a
    /// door may carry more than one direction — Dungeon's kitchen window is on
    /// both `west` and `in` — and a dictionary would pick a different one on a
    /// different run. Both go the same place; which one the transcript records
    /// should not be a coin toss.
    private static func doorDirection(
        to door: EntityID, from here: EntityID, frame: TurnFrame
    ) -> Direction? {
        guard let exits = frame.definition.exits[here] else { return nil }
        return Direction.allCases.first { direction in
            if case .door(_, let doorID) = exits[direction] { return doorID == door }
            return false
        }
    }

    static func disembark(_ command: Command, frame: TurnFrame) throws {
        let vehicle = frame.with { $0.state.playerVehicle }
        // One check for both roads: naming something you are not in reads the
        // same on foot as it does aboard something else, and `vehicle` being
        // nil makes the comparison true without a second arm. The player is the
        // exception, because `exit me` is not a claim about anything he is
        // sitting in — it is the bare verb with the subject said out loud, and
        // "You aren't in yourself." answers a question nobody asked.
        if let named = command.directObject, !named.isPlayer, named.id != vehicle {
            try refuse(frame.definition.text.notInThat(named.definiteNoun))
        }
        guard let vehicle else {
            // On foot, EXIT and LEAVE are `V-EXIT`'s own second half: a walk
            // OUT of the room. "You aren't in anything." answered a question
            // the player standing in a doorway was not asking.
            //
            // Where the room has no `out` at all — and a hidden door counts as
            // none, which is why `travel` is asked rather than the exit table —
            // the old line stands. Borrowing GO's "You can't go that way."
            // would name a direction the player never typed.
            let here = frame.with { $0.state.playerLocation }
            return try travel(
                .out, from: here, frame: frame,
                whereThereIsNoExit: frame.definition.text.notInVehicle())
        }
        frame.with { $0.state.disembark() }
        frame.say(frame.definition.text.disembarked(frame.definiteNoun(of: vehicle)))
    }

    static func examine(_ command: Command, frame: TurnFrame) throws {
        // The player's own item carries no `description(…)` trait, so that a
        // game is free to give it a `describe { }` rule; its stock text is a
        // `GameText` line instead of the generic "nothing special" shrug.
        //
        // And it is the one branch here that has to ask about the light. An
        // observer is always in their own scope, in the dark as much as in the
        // light — exactly like the things they are carrying — so `x me` is
        // answerable in a room where every noun on the floor is not, and the
        // stock line claimed a look the room had just said was impossible.
        // What you can lay a hand on you can still account for; what is lying
        // on the floor you cannot.
        //
        // The read is hoisted out of the closure below rather than taken
        // inside it, because `describeItem` calls that closure from within the
        // call producing the text and a `Line` may be `.live`; it is also
        // guarded on the noun, so the lock is taken for `x me` and for nothing
        // else.
        let dark =
            command.directObject?.id == .player
            && frame.with { scratch in
                Visibility.isDark(
                    at: scratch.state.playerLocation,
                    definition: frame.definition,
                    state: scratch.state)
            }
        try describeItem(command, frame: frame) { item in
            item.id == .player
                ? (dark
                    ? frame.definition.text.tooDarkToSeeSelf()
                    : frame.definition.text.selfDescription())
                : frame.definition.text.nothingSpecial(item.definiteNoun)
        }
    }

    static func read(_ command: Command, frame: TurnFrame) throws {
        try describeItem(command, frame: frame) { _ in frame.definition.text.nothingWritten() }
    }

    private static func describeItem(
        _ command: Command,
        frame: TurnFrame,
        fallback: (Item) -> String
    ) throws {
        let item = try requireDirectObject(command)
        let text = item.description
        frame.say(text.isEmpty ? fallback(item) : text)
    }

    /// A turn spent on purpose. A normal turn otherwise: rules run and
    /// fuses/daemons tick, which is the whole point of typing it.
    static func wait(_ frame: TurnFrame) {
        frame.say(frame.definition.text.timePasses())
    }

    static func look(_ frame: TurnFrame) {
        RoomDescriber.describeCurrentLocation(mode: .look, frame: frame)
    }

    static func inventory(_ frame: TurnFrame) {
        let held = frame.with { scratch in
            let containment = scratch.state.containment()
            func visibleNouns(_ ids: [EntityID]?) -> [GameText.Noun] {
                (ids ?? [])
                    .filter {
                        Visibility.isPerceivable(
                            $0, definition: frame.definition, state: scratch.state)
                    }
                    .map(frame.indefiniteNoun(of:))
            }
            return (containment.held[.player] ?? [])
                .filter {
                    Visibility.isPerceivable(
                        $0, definition: frame.definition, state: scratch.state)
                }
                .map { id in
                    GameText.Carried.Entry(
                        noun: frame.indefiniteNoun(of: id),
                        insideContents: Visibility.contentsVisible(
                            id, definition: frame.definition, state: scratch.state)
                            ? visibleNouns(containment.inContainer[id])
                            : [],
                        surfaceContents: visibleNouns(containment.onSurface[id]),
                        isWorn: scratch.state.wornItems.contains(id)
                    )
                }
        }
        if held.isEmpty {
            frame.say(frame.definition.text.emptyHanded())
        } else {
            frame.say(frame.definition.text.inventorySentence(held))
        }
    }

    // MARK: - Meta

    /// Also used by the pipeline's end-of-game epilogue, so the score-report
    /// format lives in exactly one place.
    ///
    /// The numbers are read under the lock and the author's closure is called
    /// *outside* it — the engine-wide rule, stated once in <doc:TheTurnPipeline>.
    /// Calling it under the lock hung SCORE and the epilogue alike for any game
    /// whose line read a `@Global`, which `Score` carrying only score, max and
    /// moves is precisely the pressure to do. Issue #402.
    static func score(_ frame: TurnFrame) {
        let (points, moves) = frame.with { ($0.state.score, $0.state.moves) }
        let line = frame.definition.text.scoreLine(points, frame.definition.maxScore, moves)
        frame.say(line)
    }

    static func version(_ frame: TurnFrame) {
        frame.say(
            frame.definition.text.banner(frame.definition.title, frame.definition.tagline))
    }

    static func quit(_ frame: TurnFrame) {
        // The pipeline's end-of-game epilogue reports the score.
        frame.with { $0.state.status = .quit }
    }

    private static func requireDirectObject(_ command: Command) throws -> Item {
        guard let item = command.directObject else {
            // The parser supplies objects for object-bearing rules; this is a
            // safety net, not a player-facing path.
            try refuse(Ctx.current.definition.text.didntUnderstand())
        }
        return item
    }

    /// Speaks a default line — a stub verb's, or a custom verb's own. Written
    /// once because the two are the same path by construction: that a game's
    /// invented verb answers exactly as the engine's own stubs do is the claim
    /// ``action(_:reach:overriding:say:)`` makes, and a second copy here is where it would
    /// quietly stop being true.
    ///
    /// The reach guard comes first, so `squeeze water` through a shut glass
    /// bottle answers what `push water` answers. Then `say`, not `reply`, so
    /// `after` rules still get their turn and the world clock advances —
    /// flailing at the chair takes time.
    ///
    /// - Parameters:
    ///   - reach: the verb's declared reach column.
    ///   - render: the sentence, given the game's text table and the command.
    ///   - command: the command being answered.
    ///   - frame: the live turn frame.
    /// - Throws: ``TurnInterrupt/refused(message:)`` when a slot the verb has
    ///   to touch is out of arm's reach.
    private static func sayLine(
        reach: Reach,
        _ render: @Sendable (GameText, Command) -> String,
        for command: Command,
        frame: TurnFrame
    ) throws {
        try requireReach(reach, for: command, frame: frame)
        frame.say(render(frame.definition.text, command))
    }

    /// Refuses a stub verb whose objects the player can see but not touch —
    /// the same `cantReach` line, from the same set, that every core physical
    /// default answers with. Which slots are checked is the stub's own call:
    /// see ``Reach``.
    private static func requireReach(
        _ reach: Reach,
        for command: Command,
        frame: TurnFrame
    ) throws {
        for case let item? in reach.slots(of: command)
        where !Visibility.isReachable(item.id, frame: frame) {
            try refuse(frame.definition.text.cantReach(item.definiteNoun))
        }
    }

    /// Stage 0: the `reach { … }` rules of whatever objects this command named.
    ///
    /// A `reach { … }` rule is settled here, ahead of every rule, because
    /// anywhere later is useless: an item that answers its own verb —
    /// `slot.before(.putIn)` — replies, and stage 4 never runs at all.
    /// Containment is *not* moved up with it, and the reason is compatibility
    /// rather than principle: each handler checks it at its own point in its own
    /// cascade of refusals, and hoisting those would change which line a dozen
    /// shipped games print. The visible consequence is that a reach rule refuses
    /// ahead of a verb's trait complaints, where containment refuses after them.
    ///
    /// Nothing to check for a game that declares no reach rules, which is every
    /// game until one opts in — that empty table is the first thing tested, and
    /// the whole cost of this stage for everybody else. Orders are skipped: a
    /// command carried out by somebody else never reaches a default action at
    /// all, and the rule speaks for where the *player* stands. Meta intents need
    /// no test of their own; every one of them declares ``Reach/notNeeded``.
    static func requireReachRules(for command: Command, frame: TurnFrame) throws {
        let rules = frame.definition.rules
        guard !rules.itemReach.isEmpty, command.actor == nil else { return }
        let requirement = reachRequirement(of: command.intent, in: frame.definition)
        for case let item? in requirement.slots(of: command)
        where !Visibility.reachRuleAllows(item.id, for: .player, frame: frame) {
            try refuse(
                rules.itemReach[item.id]?.refusal
                    ?? frame.definition.text.cantReach(item.definiteNoun))
        }
    }
}
