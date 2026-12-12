import Gnusto

/// Logic-only NPC behaviors: roaming, theft, canned reactions. The plugin
/// owns no entities and no state — position *is* the actor's placement —
/// so the host declares its actors and splices these factories into its
/// own `timers` and `rules` blocks:
///
/// ```swift
/// let actors = ActorBehaviors()
///
/// var timers: [TimedEvent] {
///     actors.roams(
///         thief, named: "thief.roam",
///         rooms: [cellar, gallery, studio])
///     actors.steals(
///         thief, named: "thief.steal",
///         candidates: [painting],
///         announcement: .naming { "A shadow relieves you of \($0)." })
/// }
/// ```
///
/// Every random decision draws from the game's seeded stream, and draws
/// happen **only after** a factory's guards pass — a daemon whose actor is
/// out of position (or whose player has nothing worth taking) consumes no
/// randomness, so transcripts that never meet the actor stay stable no
/// matter what he does elsewhere.
///
/// **None of these daemons acts for an actor whose `Actor.isUnconscious` is
/// set.** A man lying on the floor does not wander off, catch you up, or lift
/// anything out of your hands, and he draws no randomness deciding not to.
/// That flag is the engine's rather than this plugin's for a reason worth
/// knowing: what usually puts a villain down is a combat plugin, and two
/// plugins cannot see each other. `GnustoMeleeCombat` sets it and this one
/// reads it, without either library knowing the other exists.
public struct ActorBehaviors: GamePlugin {
    /// Creates the plugin.
    public init() {}

    /// A daemon that, with `chancePerTurn`, moves `actor` to a random
    /// *other* room in `rooms` — a teleport within the set, with no
    /// exit-graph awareness (a wall between two rooms in the set won't
    /// stop him). Arrival/departure lines print only when the player's
    /// room is lit and is the room being entered or left: in the dark, or
    /// a room away, movement is silent. The daemon idles (no RNG drawn)
    /// while the actor is outside `rooms` — including after `vanish()` —
    /// but the host should still `stopDaemon(_:)` on the actor's death.
    ///
    /// `when:` is an extra gate evaluated *first*, before the position guard
    /// and before any draw, exactly as `MeleeCombat.aggression(of:…)`'s is — so
    /// a roamer whose wandering is scoped (the thief holds still while you are
    /// standing in his lair) burns no randomness on the turns his gate is shut,
    /// keeping every seeded draw sequence intact. The default gate is always
    /// open, so a caller that does not pass one behaves exactly as before.
    ///
    /// - Parameters:
    ///   - actor: the NPC to teleport.
    ///   - name: the daemon's global timer name.
    ///   - rooms: the set of rooms the actor teleports within.
    ///   - percent: per-turn chance of a move, while in the set.
    ///   - condition: an extra gate, checked first — a false gate is a quiet, draw-free turn.
    ///   - arrival: line printed when the player watches the actor arrive.
    ///   - departure: line printed when the player watches the actor leave.
    /// - Returns: the roaming daemon, for the host's `timers` block.
    public func roams(
        _ actor: Actor,
        named name: String,
        rooms: [Location],
        chancePerTurn percent: Int = 50,
        when condition: @escaping @Sendable () -> Bool = { true },
        arrival: String? = nil,
        departure: String? = nil
    ) -> TimedEvent {
        daemon(name, autostart: true) {
            // The host's gate first: a false gate is a quiet turn, no draw.
            guard condition() else { return }
            // Guards before any draw, so absent or enclosed actors burn no randomness.
            guard let here = actor.standingLocation, rooms.contains(here) else { return }
            guard !actor.isUnconscious else { return }
            guard chance(percent) else { return }
            let elsewhere = rooms.filter { $0 != here }
            guard !elsewhere.isEmpty else { return }
            let destination = elsewhere[random(0...elsewhere.count - 1)]

            let playerRoom = player.location
            if let departure, playerRoom.isLit, playerRoom == here {
                say(departure)
            }
            actor.move(to: destination)
            // Re-check light *after* the move: an actor carrying a lit light
            // source illuminates the room they step into.
            if let arrival, playerRoom.isLit, playerRoom == destination {
                say(arrival)
            }
        }
    }

    /// A daemon that keeps `actor` in the player's room: each turn, if the
    /// actor is onstage but elsewhere, it teleports to wherever the player
    /// now stands. Daemons tick at the end of the turn, after the player's
    /// `go` has resolved and the new room is described, so the companion
    /// catches up the same turn and its `arrival` line trails the room
    /// description. The line prints only when the destination is lit: in
    /// the dark the companion arrives unseen. There is deliberately no
    /// `departure` line — the companion only ever moves *to* the player,
    /// so no one is ever in the room it leaves to watch it go (unlike
    /// `roams`). The daemon idles while the actor is offstage — including
    /// after `vanish()` — and the host may `stopDaemon(_:)` to park the
    /// companion for a "wait here" beat, then `startDaemon(_:)` to resume.
    /// It draws no randomness at all (unlike `roams` and `steals`), so a
    /// following companion never perturbs the seeded stream: `arrivals` is
    /// cycled by the saved turn counter, so the line varies from arrival to
    /// arrival yet stays deterministic across save and restore. Pass one
    /// line for a fixed announcement, a dozen so a constant companion does
    /// not wear his welcome out. Start the companion co-located with the
    /// player (`starts(in:)` the player's start room) to avoid a spurious
    /// arrival on turn one.
    ///
    /// `rooms:` and `when:` are the two ways to scope a follower, and they
    /// scope different things. `rooms:` is a whitelist of *destinations* — a
    /// gaoler who walks the corridors and will not set foot in a cell follows
    /// you along the one and lets you go into the other, which is what makes
    /// "somewhere he will not go" a place you can stand. `when:` is an extra
    /// gate evaluated first, exactly as ``roams(_:named:rooms:chancePerTurn:when:arrival:departure:)``'s
    /// is, for the companion who has been told to wait. Either left out is
    /// always open, so a caller that passes neither behaves exactly as before.
    ///
    /// - Parameters:
    ///   - actor: the companion NPC.
    ///   - name: the daemon's global timer name.
    ///   - rooms: the destinations he will walk into; `nil` for anywhere.
    ///   - condition: an extra gate, checked first — a false gate is a quiet turn.
    ///   - arrivals: lines printed when the companion catches up, if lit —
    ///     cycled by the turn counter; empty for a silent companion.
    /// - Returns: the following daemon, for the host's `timers` block.
    public func follows(
        _ actor: Actor,
        named name: String,
        rooms: [Location]? = nil,
        when condition: @escaping @Sendable () -> Bool = { true },
        arrivals: [String] = []
    ) -> TimedEvent {
        daemon(name, autostart: true) {
            // The host's gate first: a false gate is a quiet turn.
            guard condition() else { return }
            guard let here = actor.standingLocation else { return }  // idle while offstage/enclosed
            guard !actor.isUnconscious else { return }
            let dest = player.location
            // The whitelist is on the destination: where he *will* walk, not
            // where he happens to be standing.
            guard rooms?.contains(dest) ?? true else { return }
            guard here != dest else { return }  // already together
            actor.move(to: dest)
            if !arrivals.isEmpty, dest.isLit {
                say(arrivals[player.moves % arrivals.count])
            }
        }
    }

    /// A daemon that, when `actor` shares the player's room, rolls
    /// `chancePerTurn` and moves one random *reachable* item from `candidates`
    /// into the actor's inventory, announcing it with the stolen item's
    /// rendered name — "the silver chalice", "Ozymandias" — so the line writes
    /// no article of its own.
    /// Like the original's thief, the actor lifts a candidate from wherever it
    /// lies in the shared room: out of the player's hands, off the floor, or
    /// from inside anything open — a sack, a trophy case, a table top — to any
    /// depth. Only another actor's hands are beyond reach. The theft is
    /// announced only when the player's room is lit: in the dark you find out
    /// when you check your pockets.
    ///
    /// - Parameters:
    ///   - actor: the thieving NPC.
    ///   - name: the daemon's global timer name.
    ///   - candidates: the items eligible to be stolen.
    ///   - percent: per-turn chance of a theft, while sharing the room.
    ///   - announcement: the theft line, given the stolen item as a
    ///     `GameText.Noun` — `.naming { "You suddenly notice that \($0) vanished." }`.
    /// - Returns: the theft daemon, for the host's `timers` block.
    public func steals(
        _ actor: Actor,
        named name: String,
        candidates: [Item],
        chancePerTurn percent: Int = 30,
        announcement: GameText.Line<GameText.Noun>
    ) -> TimedEvent {
        daemon(name, autostart: true) {
            // Guards before any draw, so absent or enclosed actors burn no randomness.
            guard let here = actor.standingLocation, player.location == here else { return }
            guard !actor.isUnconscious else { return }
            // Two reach sets, unioned — the decision #119 asked for. The
            // player's is here for the pockets, which an actor's own reach set
            // never contains; the actor's is here for the room, lit or not.
            // Between them they retired the old `containers:` allowlist, which
            // saw one level and no surfaces at all.
            //
            // `possesses` is not decoration: his own hands are in his reach
            // set, so without it he re-steals his own haul and burns the roll
            // announcing it — and it has to walk all the way up, because the
            // coin in the purse he just lifted is not one his `holds` knows.
            let reachable = candidates.filter { loot in
                !actor.possesses(loot) && (loot.isReachable || loot.isReachable(from: actor))
            }
            guard !reachable.isEmpty else { return }
            guard chance(percent) else { return }
            let loot = reachable[random(0...reachable.count - 1)]
            // Rendered before the move: the line is about the thing as the
            // player last saw it, not as the thief's pocket now holds it.
            let noun = loot.definiteNoun
            loot.move(heldBy: actor)
            if player.location.isLit {
                say(announcement(noun))
            }
        }
    }

    /// A canned reply when any of the named intents target the actor —
    /// "talk to troll", "give sword to troll", whatever the host's verbs
    /// emit. One line, before-phase, ends the turn.
    ///
    /// - Parameters:
    ///   - actor: the actor the intents target.
    ///   - intents: the intents that trigger the reply.
    ///   - text: the canned reply.
    /// - Returns: the before-phase rules, for the host's `rules` block.
    @RuleBuilder
    public func reaction(
        of actor: Actor,
        for intents: [Intent],
        reply text: String
    ) -> Rules {
        for intent in intents {
            actor.before(intent) {
                guard command.actor == nil, !actor.isUnconscious else { return }
                try reply(text)
            }
        }
    }
}
