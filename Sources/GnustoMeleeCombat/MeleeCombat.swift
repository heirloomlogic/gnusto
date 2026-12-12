import Gnusto

extension TraitKey<Bool> {
    /// The item can be swung at a villain.
    public static let weapon = Self("weapon", default: false)
}

extension TraitKey<Int> {
    /// How keen a weapon is in melee — the original's per-weapon distinction.
    /// A higher value misses less and kills more; the outcome table reads it
    /// to slide the cutpoints. Defaults to `2`, the baseline table, so a plain
    /// `.weapon` with no keenness declared fights exactly as before.
    public static let weaponStrength = Self("weaponStrength", default: 2)
}

/// Zork-style-lite melee: the engine's attack verbs promoted to real behavior,
/// a weapon trait, per-villain health, a seeded outcome table (miss / wound /
/// knockout / kill), and an aggression daemon so villains hit back.
/// Deterministic under a pinned seed — every roll draws from the game's saved
/// random stream.
///
/// Add it to the game's `content` block (the verbs and the futile stage-4
/// default come along automatically), mark the weapons, then register each
/// villain and, if he fights back, splice his aggression daemon:
///
/// ```swift
/// let melee = MeleeCombat()
/// let sword = Item { name("elvish sword"); trait(.weapon, true) }
///
/// var content: GameContents { melee }
/// var rules: Rules {
///     melee.villain(troll, key: "troll", strength: 2,
///                   prose: trollProse,
///                   onDefeat: { trollDefeated = true })
/// }
/// var timers: [TimedEvent] {
///     melee.aggression(of: troll, key: "troll", named: "melee.troll",
///                      prose: trollAggression)
/// }
/// ```
///
/// The classic exchange emerges from the turn pipeline: your swing
/// resolves in the command stages, his answer lands with the end-of-turn
/// timers. One deliberate simplification, ledgered per game: player wounds
/// don't heal, and a defeated villain stays defeated.
public struct MeleeCombat: GameContent {
    /// The system's own voice — refusals that belong to the mechanics, not
    /// to any one villain. Override lines at init to re-skin.
    public struct Text: Sendable {
        /// Attacking something no villain rule claimed. Handed the target's
        /// **indefinite** name — "a rubber raft", not "the rubber raft" —
        /// because a refusal aimed at a whole category of thing is the joke
        /// `V-ATTACK` makes with `A ,PRSO`, and a line naming the category
        /// generalizes where a definite one just repeats the command back.
        public var attackFutile: GameText.Line<GameText.Noun> = .naming {
            "Attacking \($0) isn't the answer."
        }
        /// Attacking bare-handed with no registered weapon in hand. Offered the
        /// target's name, like the other three, because the source branch this
        /// stands in for (`V-ATTACK`, `gverbs.zil:180`) names the thing being
        /// swung at — the engine's own wording declines it.
        public var noWeapon: GameText.Line<GameText.Noun> =
            "Bare hands won't do it. You need a weapon."
        /// Naming a weapon that isn't one ("attack troll with feather").
        public var notAWeapon: GameText.Line<GameText.Noun> = .naming {
            "\($0.sentenceCased) is no weapon."
        }
        /// Naming a real weapon the player isn't holding.
        public var weaponNotHeld: GameText.Line<GameText.Noun> = .naming {
            "You aren't holding \($0)."
        }

        /// Creates the default combat text; override any line after construction.
        public init() {}
    }

    /// A villain's lines. Host-supplied per villain — these are inherently
    /// specific, so there are no stock defaults. `miss`/`wound` rotate via
    /// the seeded stream.
    public struct VillainProse: Sendable {
        /// Lines rotated when the player's blow misses.
        public var miss: [String]
        /// Lines rotated when the player's blow wounds.
        public var wound: [String]
        /// Printed when a blow knocks the villain unconscious.
        public var knockout: String
        /// Printed when the villain is killed — and the **last thing said about
        /// him**: `onDefeat` runs next, then the actor is removed from play.
        ///
        /// So this line has to account for the body. A death that leaves him
        /// slumped on the floor and stops there leaves a corpse the world does
        /// not hold, and one turn later the noun the sentence printed refuses.
        /// (#350)
        public var death: String

        /// Creates a villain's prose. All lines are required — villains carry no stock defaults.
        /// `miss` and `wound` must each have at least one line, so every combat
        /// outcome can speak when it occurs. Registration checks this again in
        /// case either public array changed after initialization.
        ///
        /// - Parameters:
        ///   - miss: lines rotated when the player's blow misses.
        ///   - wound: lines rotated when the player's blow wounds.
        ///   - knockout: printed when a blow knocks the villain unconscious.
        ///   - death: printed when the villain is killed, and the last thing
        ///     said about him — see ``death``.
        public init(miss: [String], wound: [String], knockout: String, death: String) {
            MeleeCombat.requireRotatingProse(miss, named: "VillainProse.miss")
            MeleeCombat.requireRotatingProse(wound, named: "VillainProse.wound")
            self.miss = miss
            self.wound = wound
            self.knockout = knockout
            self.death = death
        }
    }

    /// A villain's counter-attack lines.
    public struct AggressionProse: Sendable {
        /// Lines rotated when the villain's counter-attack misses.
        public var miss: [String]
        /// Lines rotated when the villain's counter-attack wounds.
        public var wound: [String]
        /// Handed to `die(_:)` when the last hit lands.
        public var playerDeath: String

        /// Creates a villain's counter-attack prose. `miss` and `wound` must
        /// each have at least one line, so every counter-attack outcome can
        /// speak when it occurs. Registration checks this again in case either
        /// public array changed after initialization.
        ///
        /// - Parameters:
        ///   - miss: lines rotated when the villain's counter-attack misses.
        ///   - wound: lines rotated when the villain's counter-attack wounds.
        ///   - playerDeath: handed to `die(_:)` when the last hit lands.
        public init(miss: [String], wound: [String], playerDeath: String) {
            MeleeCombat.requireRotatingProse(miss, named: "AggressionProse.miss")
            MeleeCombat.requireRotatingProse(wound, named: "AggressionProse.wound")
            self.miss = miss
            self.wound = wound
            self.playerDeath = playerDeath
        }
    }

    /// The plugin-owned combat ledger: villain health, stun counters and who is
    /// currently in a fight, keyed by registration key, plus the player's own
    /// hits. Health seeds lazily from each villain's declared strength.
    ///
    /// `stunned` counts down to zero, which reserves the final recovery turn.
    /// `stun(_:key:turnsLeft:)` sets `Actor.isUnconscious` as well, so other
    /// plugins suppress their behaviors throughout the knockout. On recovery,
    /// the daemon removes the ledger entry and asks the engine to clear the
    /// flag at commit. Every daemon sees an unconscious actor for that whole
    /// turn, regardless of execution order.
    ///
    /// A game can set the flag without a countdown. Both the finishing-blow
    /// rule and aggression honor that flag; the game is responsible for
    /// clearing it. If a melee countdown is already running, that countdown
    /// still schedules recovery. A later assignment to the flag cancels the
    /// pending recovery, as documented by `Actor.recoverAfterTurn()`.
    ///
    /// `engaged` is the source's `FIGHTBIT`: a villain is in it from the blow
    /// that starts the fight — the player's, or his own — until the two of them
    /// are no longer standing in one room. It is the whole of the difference
    /// between a villain who blocks and a villain who kills you for reading the
    /// room; see
    /// ``aggression(of:key:named:strikesFirst:playerStrength:when:prose:onRecovery:)``.
    struct Ledger: Codable, Sendable, GlobalValue {
        var health: [String: Int] = [:]
        var stunned: [String: Int] = [:]
        var engaged: Set<String> = []
        var playerHealth: Int?

        init() {}

        /// A stale save has to degrade rather than trap, the way
        /// `RoyalPuzzleGrid` does: `Global`'s getter `fatalError`s when a stored
        /// value fails to decode instead of falling back to the declared
        /// default, and save validation only checks that a `.data` case is a
        /// `.data` case — it cannot tell one payload from another. Swift's
        /// synthesized decoder ignores a property's default and demands every
        /// key, so a save written before `engaged` existed would otherwise crash
        /// the game on the first turn a villain's daemon ticked. Every field
        /// decodes leniently and keeps its default instead: a restored fight
        /// starts unengaged, which is one strike-first roll's worth of mercy and
        /// nothing worse.
        init(from decoder: any Decoder) throws {
            let box = try decoder.container(keyedBy: CodingKeys.self)
            health = (try? box.decode([String: Int].self, forKey: .health)) ?? [:]
            stunned = (try? box.decode([String: Int].self, forKey: .stunned)) ?? [:]
            engaged = (try? box.decode(Set<String>.self, forKey: .engaged)) ?? []
            playerHealth = (try? box.decodeIfPresent(Int.self, forKey: .playerHealth)) ?? nil
        }
    }

    @Global var ledger = Ledger()

    let text: Text

    /// Keeps the author-facing prose invariant beside the four consumers that
    /// select a rotating line. The arrays stay mutable for games that re-voice
    /// a villain after construction, so factories check them again at registration.
    static func requireRotatingProse(_ lines: [String], named field: String) {
        // Unlike precondition, fatalError preserves the diagnostic in Release builds.
        guard !lines.isEmpty else {
            fatalError("GnustoMeleeCombat: \(field) needs at least one line.")
        }
    }

    /// Creates the plugin with the given combat text.
    ///
    /// - Parameter text: the system-voice combat lines shared across villains.
    public init(text: Text = Text()) {
        self.text = text
    }

    /// Everything that reaches `.attack`, claimed as melee's: the engine's rows,
    /// spliced by listing the intent, and the two it adds. attack/kill/hit/fight
    /// are core vocabulary, bare-handed or `with` a weapon; stab and strike are
    /// melee's own, and always name the weapon.
    ///
    /// The spliced rows are the standard table's, so the merged table is the
    /// same either way — what listing `.attack` changes is arbitration: melee
    /// re-asserts those shapes, last-wins, over an earlier bundle that reclaimed
    /// one of them for something else.
    public var verbs: [SyntaxRule] {
        .attack
        SyntaxRule("stab", .directObject, "with", .indirectObject, intent: .attack)
        SyntaxRule("strike", .directObject, "with", .indirectObject, intent: .attack)
    }

    /// The stage-4 default for a target no villain rule claimed.
    public var actions: [IntentAction] {
        action(.attack) {
            // Every row that reaches this action carries a direct object —
            // the spliced ones and melee's own alike — so the parser cannot
            // arrive here without one. `?? "that"` is the same sort of safety
            // net `StubVerb.named`'s `didntUnderstand` branch is, not a
            // player-facing path.
            try reply(
                text.attackFutile(command.directObject?.indefiniteNoun ?? GameText.Noun("that")))
        }
    }

    /// Writes both halves of "he is out cold" at once: the ledger's countdown,
    /// which is this plugin's, and `Actor.isUnconscious`, which is the
    /// engine's and is how `GnustoActors` — a plugin that cannot see this
    /// ledger — knows to stop him roaming and picking pockets. Going through
    /// one funnel is what keeps the two from drifting.
    ///
    /// - Parameters:
    ///   - actor: the villain going down or getting up.
    ///   - key: his ledger key.
    ///   - turnsLeft: turns still to spend on the floor, or `nil` for back on
    ///     his feet. Zero is a real value: it is the last of those turns.
    func stun(_ actor: Actor, key: String, turnsLeft: Int?) {
        ledger.stunned[key] = turnsLeft
        actor.isUnconscious = turnsLeft != nil
    }

    /// The per-weapon outcome cutpoints out of 100 for one swing: miss ≤ first,
    /// wound ≤ second, knockout ≤ third, kill above. A keener weapon (higher
    /// `.weaponStrength`) misses less and kills more — the original's per-weapon
    /// tables in miniature. Strength 2 is the baseline 30/70/85 table, so an
    /// ordinary weapon fights exactly as the old fixed table did.
    static func outcomeCutpoints(weaponStrength: Int) -> (Int, Int, Int) {
        switch weaponStrength {
        case ...1: return (40, 76, 90)  // a clumsy blade — the thief's stiletto
        case 2: return (30, 70, 85)  // the baseline — the nasty knife, the troll's axe
        default: return (22, 64, 82)  // a keen blade — the elvish sword
        }
    }

    /// Picks the keenest weapon from an already stable candidate list. Equal
    /// strengths retain the first item, so the player's ID-sorted inventory
    /// supplies a deterministic tie break.
    static func strongestWeapon(in candidates: [Item]) -> Item? {
        candidates.reduce(nil) { best, item in
            guard let best else { return item }
            return item[default: .weaponStrength] > best[default: .weaponStrength]
                ? item : best
        }
    }

    /// Registers a villain: attacks against `actor` resolve a weapon, roll
    /// the outcome table, and track his health under `key`. A new knockout sets
    /// the actor's shared unconscious state before `onKnockout` runs. At zero health
    /// the death line prints, `onDefeat` runs (unbar the door, drop the
    /// loot — this is the host's composition point, before the body
    /// vanishes), and the actor is removed from play.
    ///
    /// One roll per swing against a per-weapon table (see
    /// `outcomeCutpoints(weaponStrength:)`). A villain on the floor doesn't
    /// roll — the blow lands clean, on every turn he is down, the one he spends
    /// coming round included. Down means either half: a stun this plugin took,
    /// or `Actor.isUnconscious` set by a game that knocked him out by its own
    /// means and keeps no ledger entry here.
    ///
    /// A knockout also sets `Actor.isUnconscious` — see `stun(_:key:turnsLeft:)`.
    /// It is cleared again by the villain's own
    /// ``aggression(of:key:named:strikesFirst:playerStrength:when:prose:onRecovery:)`` daemon, so
    /// a villain registered here without one stays down for good once knocked
    /// out, exactly as his stun counter already did.
    ///
    /// - Parameters:
    ///   - actor: the villain being attacked and tracked.
    ///   - key: ledger key storing this villain's health and stun.
    ///   - strength: starting health — clean hits needed to kill.
    ///   - weapons: an optional restriction on the `.weapon` items that count
    ///     against this villain. Omit it to accept every trait-marked weapon.
    ///   - prose: per-outcome combat lines (miss, wound, knockout, death).
    ///   - onKnockout: host hook run once when this attack creates a knockout, after the actor becomes unconscious. Finishing blows and externally applied unconscious state do not run it.
    ///   - onDefeat: host hook run at death, before the actor vanishes.
    /// - Returns: the `before(.attack)` rules driving the villain's combat.
    @RuleBuilder
    public func villain(
        _ actor: Actor,
        key: String,
        strength: Int,
        weapons: [Item]? = nil,
        prose: VillainProse,
        onKnockout: @escaping @Sendable () -> Void = {},
        onDefeat: @escaping @Sendable () -> Void = {}
    ) -> Rules {
        let _ = Self.requirePositiveStrength(strength, named: "villain \"\(key)\" strength")
        let _ = Self.requireRotatingProse(prose.miss, named: "VillainProse.miss")
        let _ = Self.requireRotatingProse(prose.wound, named: "VillainProse.wound")
        actor.before(.attack) {
            guard command.actor == nil, command.directObject?.id == actor.id else { return }
            try require(actor.isReachable, else: gameText.cantReach(actor.definiteNoun))
            // Resolve the weapon: `.weapon` is the source of truth, and the
            // optional list only narrows it for a villain with a special
            // vulnerability. Otherwise the player's keenest held weapon
            // serves; inventory is ID-sorted, and retaining the first equal
            // candidate makes ties deterministic too.
            let eligible: @Sendable (Item) -> Bool = { item in
                item[default: .weapon] && (weapons?.contains(item) ?? true)
            }
            let weaponUsed: Item
            if let named = command.indirectObject {
                guard eligible(named) else {
                    try refuse(text.notAWeapon(named.definiteNoun))
                }
                guard named.isHeld else {
                    try refuse(text.weaponNotHeld(named.definiteNoun))
                }
                weaponUsed = named
            } else if let best = Self.strongestWeapon(in: player.inventory.filter(eligible)) {
                weaponUsed = best
            } else {
                try refuse(text.noWeapon(actor.definiteNoun))
            }

            // `FIGHTBIT`, set where the source sets it. `HERO-BLOW`
            // (`1actions.zil:3484`) does it on the way in, before the blow is
            // resolved and before it knows whether the blow lands — so a swing
            // that misses engages him just as thoroughly as one that draws
            // blood. But it is `V-ATTACK` (`gverbs.zil:176`) that decides
            // whether `HERO-BLOW` is reached at all, and its three refusals —
            // bare hands, a weapon you aren't holding, a thing that isn't a
            // weapon — all return short of it. Those are the three above, so a
            // refused swing is not a provocation here either.
            ledger.engaged.insert(key)

            var health = ledger.health[key] ?? strength
            // Membership, not the count. The countdown rests at zero for the
            // last of the turns he is down, so `> 0` let the finishing blow
            // roll the ordinary table on that turn — see `stun(_:key:turnsLeft:)`.
            //
            // The flag is asked as well as the ledger, because a knockout does
            // not have to be this plugin's: `Actor.isUnconscious` invites a game
            // to put an actor down by its own means, and then there is no ledger
            // entry to find. Either way he is on the floor and the blow lands
            // clean. (#508)
            // Sync external wakeups: if game logic cleared `actor.isUnconscious`
            // directly, clear the stale stun countdown so an awake villain is
            // not treated as helpless.
            if ledger.stunned[key] != nil, !actor.isUnconscious {
                ledger.stunned[key] = nil
            }
            if ledger.stunned[key] != nil || actor.isUnconscious {
                // Finishing the unconscious: no roll, the blow lands clean.
                stun(actor, key: key, turnsLeft: nil)
                health = 0
            } else {
                // The original's per-weapon table: a keener weapon slides the
                // cutpoints toward the killing end (less miss, more kill). The
                // baseline (strength 2) is the historic 30/70/85 table, so an
                // ordinary weapon fights exactly as before.
                let (missMax, woundMax, knockoutMax) = Self.outcomeCutpoints(
                    weaponStrength: weaponUsed[default: .weaponStrength])
                let roll = random(1...100)
                switch roll {
                case ...missMax:
                    try reply(oneOf(prose.miss))
                case ...woundMax:
                    health -= 1
                    if health > 0 {
                        ledger.health[key] = health
                        try reply(oneOf(prose.wound))
                    }
                case ...knockoutMax:
                    ledger.health[key] = health
                    stun(actor, key: key, turnsLeft: 2)
                    onKnockout()
                    try reply(prose.knockout)
                default:
                    health = 0
                }
            }

            ledger.health[key] = 0
            say(prose.death)
            onDefeat()
            actor.vanish()
            try handled()
        }
    }

    /// Rejects non-positive strength values at registration so a villain or
    /// player combatant cannot enter a fight with zero or negative hit points.
    private static func requirePositiveStrength(_ value: Int, named label: String) {
        guard value >= 1 else {
            fatalError("GnustoMeleeCombat: \(label) was \(value); it must be at least 1.")
        }
    }

    /// The villain's own turn: while he is alive, conscious, in the player's
    /// room, and *in a fight*, each end-of-turn tick rolls once — miss ≤ 50,
    /// wound ≤ 85, an outright kill above. `playerStrength` hits end the
    /// player; wounds don't heal this phase.
    ///
    /// A villain on the floor spends his turn coming to instead, and that is
    /// the whole of his tick: it ends after the countdown, so the `when:` gate
    /// is not asked, the `strikesFirst` roll that would start a fight is not
    /// made, and no blow is rolled. He is down for every turn the ledger holds
    /// him, the last one included, where he gets up — so a knockout taken with
    /// `turnsLeft: 2` buys three ticks without a counter-attack: the tick that
    /// knocked him down and the two he spends on the floor. The unconscious
    /// flag clears at commit, so theft and movement also wait until next turn.
    /// `onRecovery` runs once on that final tick after recovery is scheduled,
    /// while the shared flag is still set for the rest of the turn.
    /// A game that sets `Actor.isUnconscious` by its own means buys the same
    /// silence, for as
    /// long as it leaves the flag set; there is no countdown behind that one,
    /// so the game clearing it is what ends it.
    ///
    /// *In a fight* is the source's `FIGHTBIT`. `I-FIGHT` (`1actions.zil:3810`)
    /// has a villain strike only once the player has engaged him or once his own
    /// `F-FIRST?` branch says he starts one, and `strikesFirst` is that branch,
    /// out of a hundred: the troll's is 33 (`1actions.zil:702`), the thief's 20
    /// (`:2064`), and the cyclops, who has no such branch at all, is 0. A fight
    /// either of them starts persists — both branches set `FIGHTBIT` — and he
    /// strikes in the turn he starts it rather than telegraphing it. `I-FIGHT`
    /// clears the bit on the villain the player is no longer standing with, so
    /// walking out ends a fight and walking back in asks the question again.
    /// Neither 0 nor 100 draws; that is `chance`'s own rule.
    ///
    /// `when:` is an extra gate evaluated before the same-room guard and
    /// before any draw — so a villain whose combat is scoped (the thief only
    /// fights in his lair) burns no randomness on the turns his gate is
    /// closed, keeping every seeded draw sequence intact. It does *not* gate
    /// coming round, which happens first: a man knocked out where his gate is
    /// shut still wakes up. Nor does it gate *disengaging*, which is the room's
    /// business rather than the host's — the source agrees, skipping the
    /// engrossed thief's turn without clearing his `FIGHTBIT` — so a man
    /// admiring a gift you handed him is still in the fight when he looks up.
    /// Gates are assumed pure: they are asked once per turn and their answer is
    /// not otherwise observed.
    ///
    /// - Parameters:
    ///   - actor: the villain who fights back each turn.
    ///   - key: ledger key sharing this villain's health, stun and engagement
    ///     with `villain`.
    ///   - name: global timer name for the counter-attack daemon.
    ///   - strikesFirst: the odds out of a hundred that he starts a fight on a
    ///     turn the player hasn't. 100 fights on sight; 0 never starts one and
    ///     only ever answers a blow.
    ///   - playerStrength: the wound that kills the player. At the default of 2
    ///     the first wound is survived and the second is fatal. The player's
    ///     wounds are one count in this bundle's ledger, shared by every
    ///     villain whose daemon it made, and the first wound starts the count
    ///     from its own villain's `playerStrength`.
    ///   - condition: an extra gate, checked first — a false gate is a quiet, draw-free turn.
    ///   - prose: per-outcome counter-attack lines (miss, wound, playerDeath).
    ///   - onRecovery: host hook run once on the final stun tick, after deferred recovery is scheduled but before it commits. Externally applied unconscious state does not run it.
    /// - Returns: the daemon rolling the villain's counter-attack each turn.
    public func aggression(
        of actor: Actor,
        key: String,
        named name: String,
        strikesFirst: Int = 100,
        playerStrength: Int = 2,
        when condition: @escaping @Sendable () -> Bool = { true },
        prose: AggressionProse,
        onRecovery: @escaping @Sendable () -> Void = {}
    ) -> TimedEvent {
        Self.requirePositiveStrength(playerStrength, named: "aggression \"\(name)\" playerStrength")
        Self.requireRotatingProse(prose.miss, named: "AggressionProse.miss")
        Self.requireRotatingProse(prose.wound, named: "AggressionProse.wound")
        return daemon(name, autostart: true) {
            // One snapshot for both guards below: `ledger` is a `@Global`, and
            // every read of one decodes the whole struct.
            let ledgered = ledger
            // Guards before any draw, so quiet turns burn no randomness.
            guard ledgered.health[key] ?? 1 > 0 else { return }

            // Both of these are read off the snapshot before anything below
            // writes, so neither can go stale under a later reordering: the
            // guards further down ask these locals and never the live ledger.
            let together = actor.location == player.location
            let wasEngaged = ledgered.engaged.contains(key)

            // Where `FIGHTBIT` is cleared. Ahead of the host's gate because
            // leaving is the room's business and a gate that shuts for two turns
            // while he admires a gift must not read as a truce; ahead of the
            // stun block because a man the player has walked away from is out of
            // the fight whether he is on his feet or not. Written only on the
            // transition, so a quiet turn re-encodes nothing.
            if !together, wasEngaged {
                ledger.engaged.remove(key)
            }
            // Coming round happens ahead of the host's gate, because it is not
            // an aggressive act: a villain knocked out somewhere his gate is
            // shut — the thief anywhere but his own lair — would otherwise
            // never wake at all. It draws no randomness, so nothing seeded
            // moves by being here.
            //
            // Recovery consumes this whole tick for every behavior. Keep the
            // shared flag set until commit, so later daemons also abstain.
            if let stunTurns = ledgered.stunned[key] {
                if actor.isUnconscious {
                    if stunTurns == 0 {
                        ledger.stunned[key] = nil
                        actor.recoverAfterTurn()
                        onRecovery()
                    } else {
                        stun(actor, key: key, turnsLeft: stunTurns - 1)
                    }
                    return
                }
                // External game code woke the actor directly; drop the stale
                // countdown and let the awake villain take their turn normally.
                ledger.stunned[key] = nil
            }
            // And a knockout the game took by its own means, which has no
            // ledger entry behind it and so no countdown to run. There is
            // nothing to do but abstain; the game that set the flag clears it
            // when it means him to get up. (#508)
            guard !actor.isUnconscious else { return }
            // The host's gate: a false gate is a quiet turn, no draw.
            guard condition() else { return }
            guard together else { return }

            // The source's `<OR <FSET? .O ,FIGHTBIT> <APPLY … ,F-FIRST?>>`, and
            // its short circuit is the point: an engaged villain asks nothing
            // and draws nothing, so a fight already in progress reads the stream
            // exactly as it did before this parameter existed. Only the
            // unengaged roll — and only here, behind the gate and behind the
            // same-room guard, so a villain alone in his lair burns no
            // randomness on the hundreds of turns nobody is standing in it.
            if !wasEngaged {
                // The source's `F-FIRST?` branch, as a probability out of a
                // hundred; `chance` itself draws nothing for 0 or 100.
                guard chance(strikesFirst) else { return }
                // He strikes in the turn he starts it: `F-FIRST?` sets
                // `FIGHTBIT` and `I-FIGHT` falls straight through to the blow.
                ledger.engaged.insert(key)
            }

            let roll = random(1...100)
            switch roll {
            case ...50:
                say(oneOf(prose.miss))
            case ...85:
                let health = (ledger.playerHealth ?? playerStrength) - 1
                if health <= 0 {
                    try die(prose.playerDeath)
                }
                ledger.playerHealth = health
                say(oneOf(prose.wound))
            default:
                try die(prose.playerDeath)
            }
        }
    }
}
