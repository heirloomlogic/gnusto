import Gnusto

extension TraitKey<Int> {
    /// Points awarded the first time this treasure is taken.
    public static let takeValue = Self("takeValue")

    /// Points awarded the first time this treasure lands in the trophy case.
    public static let depositValue = Self("depositValue")
}

/// Treasure scoring: typed point values on items, a declared table of
/// award-once registers, and take/deposit wiring for a trophy case. Add it to
/// a game's `content` block, name every award it can pay, put values on the
/// treasures, and splice one factory call into the rules:
///
/// ```swift
/// let scoring = Scoring(awards: ["cellar": 25])
///
/// let idol = Item { name("jade idol"); trait(.takeValue, 5); trait(.depositValue, 8) }
///
/// var content: GameContents { scoring }
/// var rules: Rules {
///     scoring.treasures([idol], into: trophyCase)
///     scoring.visit(cellar, register: "cellar")
/// }
/// ```
///
/// The engine's own `score` verb, status line, and end-of-game epilogue do
/// the reporting; this plugin only moves the number. **Take** value is paid
/// once per register and never taken back (re-taking a dropped treasure is a
/// no-op). **Deposit** value follows the original Zork's in-case accounting:
/// it is credited each time a treasure lands in the trophy case and debited
/// again when the treasure leaves, so the displayed score rises and falls as
/// the hoard is rearranged.
///
/// `maxScore` is still the host's own literal — the engine reads it at
/// bootstrap, before any rule can run — but it is no longer unchecked. The
/// ``awards`` table is the one place a register's value is written, so the
/// manifest and the payout cannot drift apart, and `ScoreDeclaring` hands
/// the total to the bootstrap, which warns when it disagrees with `maxScore`.
public struct Scoring: GameContent {
    /// Register names already paid out. A wrapper struct rather than a bare
    /// `Set` so the `GlobalValue` conformance is owned here, not declared
    /// retroactively on a standard-library type.
    struct Claimed: Codable, Sendable, GlobalValue {
        var names: Set<String> = []
    }

    /// Deposit registers currently credited — a treasure's key is present
    /// exactly while its deposit value is counted in the score. Withdrawing
    /// the treasure removes the key and debits the value; re-depositing adds
    /// it back. Separate from `Claimed` because deposit credit toggles,
    /// whereas take value is paid once for good.
    struct Cased: Codable, Sendable, GlobalValue {
        var names: Set<String> = []
    }

    @Global var claimed = Claimed()
    @Global var cased = Cased()

    /// Every award-once register this game can pay, and what each pays. The
    /// single source of truth: ``awardOnce(_:)`` and ``visit(_:register:)``
    /// read their points from here rather than carrying them at the call site,
    /// so the total the bootstrap checks is the total the game pays.
    ///
    /// Treasure values are *not* listed here — they are already declared on the
    /// items themselves as `.takeValue`/`.depositValue` traits, and are summed
    /// from the world.
    public let awards: [String: Int]

    /// Creates the scoring content.
    ///
    /// - Parameter awards: the award-once registers this game can pay, keyed by
    ///   register name. An empty table with no valued treasures declares
    ///   nothing, and opts the game out of the `maxScore` check.
    public init(awards: [String: Int] = [:]) {
        self.awards = awards
    }

    /// Awards a register's declared points exactly once; later calls with the
    /// same name are silent no-ops, as is a zero-point award. Callable from
    /// any rule body:
    ///
    /// ```swift
    /// let scoring = Scoring(awards: ["puzzle": 5])
    /// world.before(solveIntent) { scoring.awardOnce("puzzle") }
    /// ```
    ///
    /// A register missing from ``awards`` is an authoring error — a typo pays
    /// nothing and would silently put the game beyond its own maximum — so it
    /// traps rather than awarding zero.
    ///
    /// - Parameter register: name gating the award — paid out at most once,
    ///   and listed in ``awards``.
    public func awardOnce(_ register: String) {
        guard let points = awards[register] else {
            fatalError(
                """
                Gnusto: scoring register "\(register)" is not in the award table. \
                Add it to Scoring(awards:) — the table is what the bootstrap \
                checks maxScore against.
                """)
        }
        payOnce(register, points: points)
    }

    /// The register machinery behind ``awardOnce(_:)``, for awards whose value
    /// is declared on an item as a trait rather than in ``awards`` — the
    /// take/deposit registers ``treasures(_:into:)`` derives from entity IDs.
    /// Those are already counted by ``declaredMaxScore(items:)`` straight from
    /// the traits, so they never need a table entry.
    ///
    /// - Parameters:
    ///   - register: name gating the award — paid out at most once.
    ///   - points: points added to the score on the first call.
    func payOnce(_ register: String, points: Int) {
        guard points != 0, !claimed.names.contains(register) else { return }
        claimed.names.insert(register)
        player.score += points
    }

    /// Deducts `points` from the score — the flip side of `awardOnce`, for
    /// penalties that aren't award-once (a death toll charged every time).
    /// Unlike an award, this is not registered and can repeat.
    ///
    /// The score is a plain `Int` and may go **negative**: there is no floor.
    /// That matches the original Zork, where an early death drops you below
    /// zero, and the engine's `scoreLine` prints a negative number without
    /// complaint. Games that want a floor can clamp `player.score` themselves.
    ///
    /// - Parameter points: points subtracted from the score; may go negative.
    public func penalize(_ points: Int) {
        guard points >= 0 else {
            fatalError(
                "GnustoScoring: penalize(\(points)) requires a non-negative penalty; "
                    + "use awardOnce(_:) to award points.")
        }
        guard points != 0 else { return }
        player.score -= points
    }

    /// An `onEnter` rule that pays `register`'s declared points the first time
    /// the player enters `room`, through `awardOnce` — the event-scoring idiom
    /// (Zork's "into the cellar, +25"). Splice into the host's rules:
    ///
    /// ```swift
    /// let scoring = Scoring(awards: ["cellar": 25])
    /// scoring.visit(cellar, register: "cellar")
    /// ```
    ///
    /// - Parameters:
    ///   - room: the location whose first entry pays out.
    ///   - register: name gating the award through ``awardOnce(_:)``, and
    ///     listed in ``awards``.
    /// - Returns: the `onEnter` rule scoring the first visit.
    public func visit(_ room: Location, register: String) -> Rule {
        room.onEnter {
            awardOnce(register)
        }
    }

    /// For each treasure: the first `take` pays its `.takeValue` (once, for
    /// good), and its `.depositValue` follows the trophy case — credited when
    /// the treasure lands inside, debited when it is taken back out, the
    /// original's in-case accounting. Register keys derive from the item's
    /// entity ID ("take.greenGem") — the property it was declared as, dotted
    /// under its bundle for a treasure a `GameContent` declares
    /// ("take.AtticContent.greenGem") — so two treasures that share a display
    /// name still score separately, and rewording a treasure's `name` in a
    /// later build does not strand the credit a player's save is holding.
    ///
    /// Save format 3 introduced these keys. Older saves are rejected before
    /// their state is installed, because their name-derived credits would
    /// otherwise be awarded again. Start a fresh game after that rejection;
    /// compatible saves retain the entity-ID ledger through restoration.
    ///
    /// Splice into the host's rules:
    ///
    /// ```swift
    /// scoring.treasures([painting, egg], into: trophyCase)
    /// ```
    ///
    /// The deposit ledger is **reconciled against the case's contents**, not
    /// only against the verbs that usually fill and empty it. `take` and
    /// `put in` settle it on the spot, so a rule that reads `player.score` in
    /// the same turn, or ends the game on it, sees the number it expects. A
    /// treasure moved any other way — a thief's `move(heldBy:)`, a death that
    /// scatters the inventory, a rule of the host's own — is caught at the
    /// start of the next costing turn and at the end of this one, whichever
    /// comes first. The one window is a free turn typed straight after a
    /// daemon's theft: `score` there still reads the credit the case no longer
    /// earns, and the next `wait` corrects it.
    ///
    /// - Parameters:
    ///   - items: treasures whose take and deposit values are scored.
    ///   - trophyCase: the container whose contents pay each `.depositValue`.
    /// - Returns: the take/deposit rules scoring every treasure.
    @RuleBuilder
    public func treasures(_ items: [Item], into trophyCase: Item) -> Rules {
        for item in items {
            item.after(.take) {
                payOnce("take.\(item.id)", points: item[.takeValue] ?? 0)
                reconcileDeposits(of: [item], in: trophyCase)
            }
            // The after-rule fires for *any* container; only the trophy case
            // pays, which the reconcile reads off the case itself.
            item.after(.putIn) {
                reconcileDeposits(of: [item], in: trophyCase)
            }
        }
        // The backstop, for every move that is not one of those two verbs.
        // Before the timers tick as well as after, because a daemon's theft
        // lands after the after-rules have run.
        world.beforeEachTurn { reconcileDeposits(of: items, in: trophyCase) }
        world.afterEachTurn { reconcileDeposits(of: items, in: trophyCase) }
    }

    /// Brings each treasure's deposit credit into line with where it is:
    /// credited exactly while it sits in the case, debited when it does not.
    /// Idempotent, and silent on a treasure whose credit already matches, so
    /// it is safe to call as often as the case might have changed.
    ///
    /// The ledger is a `@Global`, and a `@Global` holding a struct is boxed as
    /// JSON on every read and write — so this reads it once, settles every
    /// treasure against the copy, and writes it back only if something moved.
    /// A quiet turn over Zork 1's nineteen treasures costs one decode.
    ///
    /// - Parameters:
    ///   - items: the treasures.
    ///   - trophyCase: the case their deposit values follow.
    func reconcileDeposits(of items: [Item], in trophyCase: Item) {
        let before = cased
        var ledger = before
        for item in items {
            let key = "deposit.\(item.id)"
            let inCase = trophyCase.holds(item)
            guard inCase != ledger.names.contains(key) else { continue }
            if inCase {
                ledger.names.insert(key)
                player.score += item[.depositValue] ?? 0
            } else {
                ledger.names.remove(key)
                player.score -= item[.depositValue] ?? 0
            }
        }
        if ledger.names != before.names { cased = ledger }
    }
}

// MARK: - The maxScore check

extension Scoring: ScoreDeclaring {
    /// Everything this plugin can pay over a complete playthrough: the declared
    /// ``awards`` table, plus every treasure's `.takeValue` and `.depositValue`.
    /// The bootstrap compares the total against the game's `maxScore`.
    ///
    /// Treasure values are read from the items rather than the table because
    /// that is where an author already declares them; the two halves of a
    /// treasure both pay at most once over a playthrough, so the ceiling is
    /// their sum.
    ///
    /// - Parameter items: every item in the assembled world.
    /// - Returns: the total, or `nil` when this game declared nothing to check.
    public func declaredMaxScore(items: [Item]) -> Int? {
        let hasTreasureValues = items.contains {
            $0[.takeValue] != nil || $0[.depositValue] != nil
        }
        guard !awards.isEmpty || hasTreasureValues else { return nil }
        let treasureValue = items.reduce(0) { total, item in
            total + (item[.takeValue] ?? 0) + (item[.depositValue] ?? 0)
        }
        return awards.values.reduce(0, +) + treasureValue
    }
}
