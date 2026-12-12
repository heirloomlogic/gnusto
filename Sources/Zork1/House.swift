import Gnusto
import GnustoMeleeCombat
import GnustoScoring

extension TraitKey<Bool> {
    /// A room where a container can be filled with water. None exist in the
    /// current slice — the reservoir and its shores arrive with the dam — so
    /// the trait ships dormant, ready for those rooms to set it. The liquid
    /// verbs (`fill`/`drink`/`pour`) are live now regardless; see `FIDELITY.md`.
    public static let waterSource = Self("waterSource", default: false)
}

/// The interior of the White House: kitchen, living room, attic, and the
/// cellar the trap door drops into. The region beyond the cellar (East of
/// Chasm, Gallery, Studio) is ``ZorkCellar``'s; the troll passage north and
/// the maze are later phases — see `FIDELITY.md`.
///
/// The trap door joins two rooms this bundle owns outright (`livingRoom`
/// and `cellar`), so it's wired below in this bundle's own `map`. The
/// kitchen window is different: it's a door between this bundle's `kitchen`
/// and `ZorkAboveGround.behindHouse`, a room this bundle doesn't own, so
/// *that* exit is wired by the host, ``Zork1``, at the top level — the
/// ordinary way two bundles' geography meets (as are the cellar's exits
/// into ``ZorkCellar``).
struct ZorkHouse: GameContent {
    // MARK: - Rooms

    let kitchen = Location {
        name("Kitchen")
    }

    let livingRoom = Location {
        name("Living Room")
    }

    let attic = Location {
        name("Attic")
        description(Prose.attic)
        dark
    }

    let cellar = Location {
        name("Cellar")
        description(Prose.cellar)
        dark
    }

    // MARK: - Kitchen

    /// The door between `ZorkAboveGround.behindHouse` and `kitchen`. Starts
    /// closed; "slightly ajar" (Prose.kitchenWindow) is flavor text, not a
    /// distinct open/closed state of its own.
    let window = Item.scenery(
        "kitchen window",
        adjectives: "kitchen", "narrow"
    ) {
        openable
    }

    let sack = Item {
        name("brown sack")
        adjectives("brown")
        // (#407) The listing line names hot peppers; the pepper nouns are the
        // sack's smell, not a thing apart.
        synonyms("peppers", "pepper")
        firstSight(Prose.sackFirstSight)
        container
        openable
    }

    let garlic = Item {
        name("clove of garlic")
        adjectives("clove")
        synonyms("clove")
        description(Prose.garlic)
    }

    /// No listing line. `LUNCH`'s only sentence is an `LDESC`, and the sandwich
    /// sits inside the sack on the kitchen table — a level below anything a room
    /// description walks — so the line could print on no turn. See `FIDELITY.md`.
    let lunch = Item {
        name("lunch")
        adjectives("hot", "pepper")
        synonyms("food", "sandwich", "dinner")
    }

    let bottle = Item {
        name("glass bottle")
        adjectives("glass", "clear")
        synonyms("container")
        firstSight(Prose.bottleFirstSight)
        container
        openable
        transparent
    }

    let water = Item {
        name("quantity of water")
        adjectives("quantity")
        synonyms("quantity", "liquid", "h2o")
        description(Prose.water)
    }

    // MARK: - (#407) scenery: nouns the room prose prints

    /// (#407) Named by `Prose.kitchen(windowOpen:)`.
    let kitchenTable = Item.scenery(
        "kitchen table",
        adjectives: "kitchen", "wooden",
        synonyms: "table",
        description: Prose.kitchenTable
    ) {
        surface
    }

    /// (#407) Named by `Prose.kitchen(windowOpen:)`.
    let kitchenStaircase = Item.scenery(
        "dark staircase", adjectives: "dark", synonyms: "stairway", "stairs", description: Prose.kitchenStaircase)

    /// (#407) Named by `Prose.kitchen(windowOpen:)`.
    let kitchenPassage = Item.scenery("passage", description: Prose.kitchenPassage)

    /// (#407) Named by `Prose.kitchen(windowOpen:)`. The Studio's chimney is
    /// a ``ZorkCellar`` item in another room; this is the kitchen's own flue.
    let kitchenChimney = Item.scenery(
        "dark chimney", adjectives: "dark", synonyms: "chimney", description: Prose.kitchenChimney)

    /// (#407) Named by `Prose.livingRoom`.
    let livingRoomDoorway = Item.scenery("doorway", description: Prose.livingRoomDoorway)

    /// (#407) Named by `Prose.livingRoom` — the west door, not the trap door.
    let livingRoomDoor = Item.scenery("wooden door", adjectives: "old", "wooden", description: Prose.livingRoomDoor)

    /// (#685) The opening named by the Living Room after the cyclops flees.
    let cyclopsOpening = Item.scenery(
        "cyclops-shaped opening", synonyms: "opening", description: Prose.strangePassageOpening
    ) {
        hidden
    }

    /// (#407) Named by `Prose.livingRoom`.
    let gothicLettering = Item.scenery(
        "gothic lettering", adjectives: "gothic", "strange", synonyms: "lettering", "letters", "writing",
        description: Prose.gothicLettering)

    /// (#407) Named by `Prose.attic`.
    let atticStairway = Item.scenery("stairway", description: Prose.atticStairway)

    /// `ATTIC-TABLE`. The room description does not name it — the source marks
    /// it `NDESCBIT` — but the knife's listing line does, so the noun has to
    /// answer. The knife stands on it, which is what makes that line true.
    let atticTable = Item.scenery("table", description: Prose.atticTable) {
        surface
    }

    /// (#407) Named by `Prose.cellar`.
    let cellarPassageway = Item.scenery(
        "narrow passageway", adjectives: "narrow", synonyms: "passageway", "passage",
        description: Prose.cellarPassageway)

    /// (#407) Named by `Prose.cellar`.
    let cellarCrawlway = Item.scenery("crawlway", description: Prose.cellarCrawlway)

    /// (#407) Named by `Prose.cellar`.
    let cellarRamp = Item.scenery(
        "steep metal ramp", adjectives: "steep", "metal", synonyms: "ramp", description: Prose.cellarRamp)

    // MARK: - Living Room

    /// A real light source with finite fuel: two fuses (dim warning, then
    /// out for good) that run only while it burns — turning it off banks
    /// the remaining turns. Its examine text is a two-state trait on
    /// `\.isLit`, and its listing line is `LAMP`'s `FDESC`.
    let lantern = Item {
        name("brass lantern")
        adjectives("brass")
        synonyms("lamp")
        lightSource
        description(when: \.isLit, Prose.lanternOn, otherwise: Prose.lanternOff)
        firstSight(Prose.lanternFirstSight)
    }

    /// Fuel remaining on the dim-warning fuse while the lantern is off.
    /// Scaled toward the original's long burn now that the game is playable
    /// end to end (the earlier tiny values only existed so a Phase-7
    /// transcript could watch it die) — a first orange warning at 200 turns,
    /// a last-gasp warning at 225, dark for good at 230. See `FIDELITY.md`.
    @Global var lanternDimIn = 200
    /// Fuel remaining on the last-gasp fuse (the final warning before dark).
    @Global var lanternLastGaspIn = 225
    /// Fuel remaining on the burn-out fuse while the lantern is off.
    @Global var lanternDiesIn = 230
    @Latch var lanternBurnedOut

    let sword = Item {
        name("elvish sword")
        adjectives("elvish")
        firstSight(Prose.swordFirstSight)
        trait(.weapon, true)
        trait(.weaponStrength, 3)  // a keen elvish blade — best of the hero's arms
        trait(.sharp, true)  // holes the river boat — see ZorkRiver
    }

    /// Pushing the rug reveals the hidden trap door — the same Task 4
    /// acceptance pattern the leaves/grating pair in `ZorkAboveGround` uses.
    let rug = Item.scenery("oriental rug", adjectives: "oriental", description: Prose.rug)

    /// Shared between `livingRoom` and the stub `cellar`: opening it from
    /// either side is the same state, so the classic "trap door slams shut
    /// behind you" moment (`cellar.onEnter` below) is felt from both rooms.
    /// Whether the bolt above is actually thrown is `trapDoorBarred` —
    /// set and cleared by the host's thief rules (`Zork1.rules`), since
    /// the bar spans this bundle's door and `ZorkCellar`'s thief.
    let trapDoor = Item.scenery(
        "trap door",
        description: Prose.trapDoor
    ) {
        openable
        hidden
    }

    /// True while the thief has the bolt thrown from above. One-sided:
    /// opening from the living room is never barred (the bolt is on top).
    @Global var trapDoorBarred = false

    let trophyCase = Item.scenery("trophy case") {
        container
        openable
        transparent
    }

    /// Starts sealed inside the egg, placed by the host across bundles.
    /// Destructive opening or a fall ruins it only while still inside.
    /// Careful thief opening preserves the bird: six points for the find,
    /// four for the case, and a songbird that drops the bauble when wound
    /// among the trees.
    let canary = Item {
        name("golden clockwork canary")
        adjectives("golden", "clockwork")
        synonyms("canary", "bird")
        description(Prose.canary)
        // The original's values: 6 for the find, 4 for the case.
        trait(.takeValue, 6)
        trait(.depositValue, 4)
    }

    /// The bird left inside a damaged shell. Worthless in this port; the
    /// source's one-point deposit differs, as recorded in FIDELITY.md.
    let brokenCanary = Item {
        name("broken clockwork canary")
        adjectives("broken", "mangled", "clockwork")
        synonyms("canary", "bird")
        firstSight(Prose.brokenCanaryFirstSight)
        description(Prose.brokenCanary)
    }

    /// The beautiful brass bauble the songbird drops when the intact canary is
    /// wound in the forest — one for the find, one for the case. It starts
    /// offstage (``.nowhere``) and only reaches the world through that trick.
    let bauble = Item {
        name("brass bauble")
        adjectives("brass", "beautiful")
        synonyms("bauble")
        description(Prose.bauble)
        trait(.takeValue, 1)
        trait(.depositValue, 1)
    }

    /// Whether the songbird has already answered the canary. The bauble drops
    /// exactly once; a second winding only chirps.
    @Latch var baubleDropped

    // MARK: - Attic

    let rope = Item {
        name("coil of rope")
        adjectives("coil")
        firstSight(Prose.ropeFirstSight)
    }

    let knife = Item {
        name("nasty knife")
        adjectives("nasty")
        firstSight(Prose.knifeFirstSight)
        trait(.weapon, true)
        trait(.sharp, true)  // holes the river boat — see ZorkRiver
    }

    // MARK: - Map

    var map: WorldMap {
        livingRoom.east(kitchen)
        kitchen.west(livingRoom)
        kitchen.up(attic)
        attic.down(kitchen)
        livingRoom.down(cellar, via: trapDoor)
        cellar.up(livingRoom, via: trapDoor)
        // The cellar's north passage into the Troll Room crosses into
        // ZorkCellar's territory, so the host wires it (Zork1.map).

        sack.starts(on: kitchenTable)
        garlic.starts(inside: sack)
        lunch.starts(inside: sack)
        bottle.starts(on: kitchenTable)
        water.starts(inside: bottle)
        kitchenTable.starts(in: kitchen)
        kitchenStaircase.starts(in: kitchen)
        kitchenPassage.starts(in: kitchen)
        kitchenChimney.starts(in: kitchen)
        livingRoomDoorway.starts(in: livingRoom)
        livingRoomDoor.starts(in: livingRoom)
        cyclopsOpening.starts(in: livingRoom)
        gothicLettering.starts(in: livingRoom)
        atticStairway.starts(in: attic)
        atticTable.starts(in: attic)
        cellarPassageway.starts(in: cellar)
        cellarCrawlway.starts(in: cellar)
        cellarRamp.starts(in: cellar)

        lantern.starts(in: livingRoom)
        sword.starts(in: livingRoom)
        rug.starts(in: livingRoom)
        trapDoor.starts(in: livingRoom)
        trophyCase.starts(in: livingRoom)

        rope.starts(in: attic)
        knife.starts(on: atticTable)

        // The canary rides sealed inside the egg, but the egg lives in
        // ``ZorkAboveGround``, so the host places the canary inside it
        // (`Zork1.map`). The broken twin stays offstage until shell damage
        // trades it in.
    }

    // MARK: - Rules

    var rules: Rules {
        trophyCase.describe {
            let contents = trophyCase.contents.filter(\.isRevealed).map(\.indefiniteNoun)
            if contents.isEmpty { return gameText.emptyContainer(trophyCase.definiteNoun) }
            return gameText.inTheContainer(
                .init(item: .list(contents), holder: trophyCase.definiteNoun))
        }

        // `KITCHEN-WINDOW-F` falls through to the stock answer once the window
        // is open. Return that answer explicitly: blank calculated prose is an
        // author error, and using `gameText` keeps Zork's override authoritative.
        window.describe {
            window.isOpen ? gameText.nothingSpecial(window.definiteNoun) : Prose.kitchenWindow
        }

        // The window is the door on the house's east side, so `isOpen` is the
        // state both its own description and the Kitchen's paragraph are claims
        // about. Behind House's twin of this is the host's, since that room
        // belongs to `ZorkAboveGround` and this window does not.
        kitchen.describe { Prose.kitchen(windowOpen: window.isOpen) }

        // Not `require`: that helper is hardwired to `refuse` (see
        // `Sources/Gnusto/Declarations/Helpers.swift`), but "already moved"
        // needs to fully own the turn's response (`reply`), not just block
        // a default action with a complaint. Same reasoning at
        // `leaves.before` in `AboveGround.swift`.
        rug.before(.push) {
            guard !trapDoor.isRevealed else { try reply(Prose.rugAlreadyMoved) }
            trapDoor.reveal()
            try reply(Prose.rugMoveEmbellishment)
        }

        // The classic moment: descending through the trap door slams it shut
        // behind you. It can still be re-opened from the cellar side for now
        // (the thief who bars it arrives in Phase 8 — see `FIDELITY.md`).
        cellar.onEnter {
            guard trapDoor.isOpen else { return }
            trapDoor.isOpen = false
            say(Prose.trapDoorSlam)
        }

        // Shell damage spans the egg in AboveGround and the canary here;
        // the host declares that shared lifecycle (`Zork1.rules`).

        // The lantern's fuel economy: the fuses run only while it burns.
        lantern.before(.turnOn) {
            try require(!lanternBurnedOut, else: Prose.lanternSpent)
        }
        lantern.after(.turnOn) {
            if lanternDimIn > 0 {
                startFuse("lanternDim", after: lanternDimIn)
            }
            if lanternLastGaspIn > 0 {
                startFuse("lanternLastGasp", after: lanternLastGaspIn)
            }
            startFuse("lanternDies", after: lanternDiesIn)
        }
        lantern.after(.turnOff) {
            // Bank what's left on all three fuses, then stop the clock — no
            // fuel burns while the lantern is off.
            lanternDimIn = fuseRemaining("lanternDim") ?? 0
            lanternLastGaspIn = fuseRemaining("lanternLastGasp") ?? 0
            lanternDiesIn = fuseRemaining("lanternDies") ?? 0
            stopFuse("lanternDim")
            stopFuse("lanternLastGasp")
            stopFuse("lanternDies")
        }

        // V-EAT checks lunch possession at one containment level. GARLIC-F
        // consumes accessible garlic without that possession check.
        lunch.before(.eat) {
            guard lunch.isReachable else { try refuse(gameText.cantReach(lunch.definiteNoun)) }
            guard lunch.isHeld || player.inventory.contains(where: { $0.holds(lunch) }) else {
                try refuse(Prose.lunchNotHeld)
            }
            lunch.vanish()
            try reply(Prose.lunchEaten)
        }
        garlic.before(.eat) {
            guard garlic.isReachable else { try refuse(gameText.cantReach(garlic.definiteNoun)) }
            garlic.vanish()
            try reply(Prose.garlicEaten)
        }

        // Liquids. Water lives in the bottle and can't be carried loose — it
        // slips through your fingers. Drinking or pouring empties the bottle;
        // refilling needs a water source, of which this slice has none yet
        // (the reservoir arrives with the dam — see `FIDELITY.md`), so `fill`
        // reports there's nothing to fill from.
        water.before(.take) {
            try refuse(Prose.waterSlipsAway)
        }
        water.before(.drink) {
            try require(bottle.holds(water), else: Prose.nothingToDrink)
            try require(bottle.isOpen, else: Prose.bottleNeedsToBeOpen)
            water.vanish()
            try reply(Prose.drinkWater)
        }
        water.before(.pour) {
            try require(bottle.holds(water), else: Prose.nothingToPour)
            try require(bottle.isOpen, else: Prose.bottleNeedsToBeOpen)
            water.vanish()
            try reply(Prose.bottleEmptied)
        }
        bottle.before(.fill) {
            try require(bottle.isOpen, else: Prose.bottleNeedsToBeOpen)
            guard !bottle.holds(water) else { try reply(Prose.bottleAlreadyFull) }
            try require(player.location[default: .waterSource], else: Prose.noWaterSource)
            water.move(inside: bottle)
            try reply(Prose.bottleFilled)
        }
    }

    /// The three rungs of the burn-down. A fuse's text lands wherever the
    /// player happens to be standing, so each rung is said *from* the lamp: a
    /// line about how a flame looks is for somebody who can see the flame. The
    /// fuel runs out either way — a lamp left burning two hundred feet down
    /// burns itself dry whether or not anybody is there to watch — so only the
    /// `say` is conditional.
    var timers: [TimedEvent] {
        fuse("lanternDim", after: 200) {
            say(Prose.lanternDim, from: lantern)
        }
        fuse("lanternLastGasp", after: 225) {
            say(Prose.lanternLastGasp, from: lantern)
        }
        fuse("lanternDies", after: 230) {
            // Said before the change, not after: a lamp lying on the floor of
            // the room the player is standing in is the light in that room, and
            // putting it out takes the room's own contents out of sight. The
            // player watched it happen; they get told.
            $lanternBurnedOut.trips()
            say(Prose.lanternDies, from: lantern)
            lantern.isLit = false
        }
    }
}
