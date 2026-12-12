extension TraitKey<Int> {
    /// How much an item counts against ``Burden``'s carrying cap. Defaulted to
    /// 5, so an item with no declared weight still has some; a game sets the
    /// heavy ones — `trait(.weight, 20)` — and leaves the rest.
    public static let weight = Self("weight", default: 5)
}

/// A carrying limit. Every takeable item has a ``TraitKey/weight``, and the sum
/// of everything in the player's hands — counted recursively, so a loaded sack
/// brings its contents along — may not exceed ``carryCap``. A `take` that would
/// tip the load over is refused before it happens.
///
/// A world-wide `before(.take)` rule with no rooms of its own, added to the
/// game's `content` like any other bundle:
///
/// ```swift
/// let burden = Burden(carryCap: 100)
///
/// var content: GameContents { burden }
/// ```
///
/// The refusal is ``GameText/handsFull``, re-voiced like any other stock line:
/// `text.handsFull = "You're holding too many things already!"`.
///
/// **The cap is asked early and answers last.** The rule is world scope, so
/// it runs at stage 1, ahead of the game's own location and item rules and
/// ahead of `take` itself. Not ahead of everything the game writes: the
/// bootstrap files a game's own rules before any module's, so a
/// `world.before(.take)` the game declares is asked before the cap is.
///
/// Stage 1 is what holds the cap for a game that replaces the verb with an
/// `action(.take)` of its own, and what stops a `before(.take)` rule that
/// changes the world from committing its change and then being told the
/// player's hands are full. A cap refusal also unwinds before the room's
/// `beforeEachTurn` upkeep runs, which is what a stage-1 refusal has always
/// done.
///
/// Running first would make "no room in your hands" answer for every refusal
/// `take` owns, which is the broad line printed over the specific one. So the
/// rule consults `take`'s own ladder before it speaks, and says nothing
/// whenever `take` has a more particular answer: taking yourself, taking a
/// person, taking what you already hold or wear, taking scenery, taking what
/// you cannot reach, taking the vehicle you are standing in. An order given to
/// somebody else is not weighed at all — the cap is about the player's hands.
///
/// A refusal the *game* writes in a `before(.take)` rule of its own is stage 3
/// and so is printed only if the cap passed. Put it in a `reach { … }` rule to
/// have it answer first.
///
/// Weight already in the player's hands is not weighed twice. Taking something
/// out of a sack they are carrying does not change the load, so the cap has no
/// opinion about it however full the sack is.
///
/// ``Item/burden`` and ``Player/burden`` weigh the way the cap weighs, so a
/// game's own load gates — a crack too narrow for a coffin, a rope that holds
/// for fewer turns the more you carry — ask the same question the cap does.
public struct Burden: GameContent {
    /// The most weight the player can hold at once.
    public let carryCap: Int

    /// Creates a carrying limit.
    ///
    /// - Parameter carryCap: the most weight the player can hold at once.
    public init(carryCap: Int) {
        self.carryCap = carryCap
    }

    /// The one rule: a `take` that would tip the load over the cap is refused
    /// before it happens — unless `take` has a more specific refusal of its
    /// own, in which case that one is the answer and this says nothing.
    public var rules: Rules {
        world.before(.take) {
            // Somebody else's arms are not the player's hands.
            guard command.actor == nil, let target = command.directObject else { return }
            // Weight already in the player's hands is not weighed twice:
            // lifting the garlic out of the sack they are carrying changes
            // the load by nothing, however full the sack is.
            // Read outside the `frame.with { … }` below: a proxy resolves
            // through the frame, and the lock is not reentrant.
            let id = target.id
            let frame = Ctx.current
            let (alreadyHeld, playerBurden, targetBurden): (Bool, Int, Int) = frame.with {
                scratch in
                if scratch.state.isPossession(id, of: .player) {
                    return (true, 0, 0)
                }
                let index = scratch.state.containment()
                let carried = index.closure(under: index.held[.player] ?? [])
                let targetClosure = index.closure(under: [id])
                let definitions = frame.definition.items
                return (
                    false,
                    Self.sumWeights(of: carried, definitions: definitions),
                    Self.sumWeights(of: targetClosure, definitions: definitions)
                )
            }
            guard !alreadyHeld else { return }
            let (total, overflow) = playerBurden.addingReportingOverflow(targetBurden)
            let exceeds = overflow ? (playerBurden > 0 && targetBurden > 0) : total > carryCap
            guard exceeds else { return }
            // Over the cap — but only say so where `take` would otherwise have
            // lifted it. Every line `take` owns is about this particular
            // thing, and so outranks the broadest answer the verb has.
            guard DefaultActions.takeRefusal(for: target, frame: frame) == nil else { return }
            try refuse(gameText.handsFull(target.definiteNoun))
        }
    }

    fileprivate static func sumWeights(
        of ids: Set<EntityID>, definitions: [EntityID: ItemDefinition]
    ) -> Int {
        var total = 0
        for id in ids {
            let weight = TraitKey<Int>.weight.value(
                for: definitions[id]?.customTraits[TraitKey<Int>.weight.name], of: .item)
            let (sum, overflow) = total.addingReportingOverflow(weight)
            total = overflow ? (weight >= 0 ? Int.max : Int.min) : sum
        }
        return total
    }
}

extension Item {
    /// The item's own ``TraitKey/weight`` plus that of everything inside it, all the way down — a full sack weighs its own 5 plus the garlic and the lunch. Each item contributes once if malformed runtime state contains a placement cycle.
    public var burden: Int {
        Self.totalBurden(of: [self])
    }

    /// Sums every item reachable below `roots` once. The containment index's closure carries the cycle guard for this downward walk.
    fileprivate static func totalBurden(of roots: [Item]) -> Int {
        let frame = Ctx.current
        let rootIDs = roots.map(\.id)
        let reachable = frame.with { scratch in
            scratch.state.containment().closure(under: rootIDs)
        }
        return Burden.sumWeights(of: reachable, definitions: frame.definition.items)
    }
}

extension Player {
    /// Everything in the player's hands, weighed the way ``Burden`` weighs it: contents included, all the way down, with each reachable item counted once.
    public var burden: Int {
        Item.totalBurden(of: inventory)
    }
}
