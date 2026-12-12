import Gnusto
import GnustoClock
import GnustoConversation

extension Intent {
    /// Put a name in the record: `accuse mrs. vane`. There is no taking it
    /// back — an accusation you can take back costs nothing, and a clock you
    /// can outlast is scenery.
    #verb("accuse", ["accuse", .directObject])
}

/// What the player has worked out, in the order the case wants it worked out:
/// the cook's testimony kills the alibi, the receipt breaks the boarder, the
/// boarder gives up the lie he told the mother, and the glove breaks her.
/// The ledger and the letters retire the two lurid explanations on the way.
extension Fact {
    /// Mrs. Kettle saw Teague come through her kitchen — the drugstore alibi
    /// is dead.
    static let kettleSawTeague = Fact("kettleSawTeague")
    /// The receipt is stamped 6:05: he went to the drugstore *after*, to buy
    /// the alibi, and he has admitted it.
    static let teagueRecanted = Fact("teagueRecanted")
    /// The keystone: Teague told Constance her son had gone out. Knowing this
    /// is what separates the full ending from the partial one.
    static let teagueLied = Fact("teagueLied")
    /// The ledger's last four pages: notebooks were going up the arroyo a few
    /// pages at a time.
    static let notebooksSold = Fact("notebooksSold")
    /// The glove has been shown to Constance, and she has stopped trying.
    static let constanceBroke = Fact("constanceBroke")
    /// The letters have been read in front of Delphine; the red herring dies.
    static let delphineCleared = Fact("delphineCleared")
}

/// A one-evening mystery on a wall clock: a rocketry man dies in his own
/// carriage house at 5:46, the county coroner is due at 6:50, and what he
/// writes down is what happened.
///
/// This is the demo game for the engine's mystery-genre work (issue #40). It
/// proves the parts an exploration adventure never needed — a time-of-day
/// clock, NPCs who keep a timetable, and conversation about abstract subjects
/// — by making each of them load-bearing rather than decorative. The story
/// and its mechanics contract live in `docs/games/fulminate.md`; read that
/// before rewriting any of the prose here, since several beats are carrying a
/// tested engine behavior.
///
/// The evening is complete: the house, the clock, five suspects on their
/// rounds, the interrogation, the evidence chain, and an accusation that ends
/// the game one of three ways.
///
/// Original: Julian Vane is fictional. The setting borrows the shape of a real
/// 1952 Pasadena explosion; the crime, the household, and every person in it
/// are invented, and no accusation here is made of anyone who lived. Every
/// character is a type of the period, never a portrait of a person.
struct Fulminate: Game {
    let title = "Fulminate"
    let tagline = "Pasadena, June 1952."
    let intro = """
        The letter said somebody had been in his lab and nothing had been taken, and that the second part was what
        worried him. It was signed with a fountain pen that had been going dry.

        The streetcar puts you on Orange Grove at half past five. Millionaire's Row, they used to call it, back when
        the money was still here. The house is the fourth one down, and it was somebody's idea of a palace once.

        Mrs. Vane lets you in without asking who you are, which tells you something about the number of people who
        come to this door.
        """

    /// Two minutes a turn, from half past five. Every alibi in this house is
    /// stated as a time, so the clock is not scenery — it is the instrument
    /// the case is measured with.
    let clock = Clock(startingAt: TimeOfDay(17, 30), minutesPerTurn: 2, text: clockText)

    /// The one clock line this house re-voices: the watch is the player's,
    /// so the time is read off it. A `static`, for the reason ``talkText`` is.
    static let clockText: Clock.Text = {
        var text = Clock.Text()
        text.timeIs = .naming { "Your watch says \($0)." }
        return text
    }()

    /// The interrogation layer. `properName` handles the articles; this one
    /// line is here because a woman who looks at a thing and looks away says
    /// more about the house than "shows no interest" does.
    ///
    /// `sentenceCase` because the phrase arrives rendered and this line opens
    /// with it. Five of the six actors carry `properName` and capitalise
    /// themselves, which hid it; the patrolman doesn't, and printed "the
    /// patrolman looks at it and looks away."
    let talk = Conversation(text: talkText)

    /// The one conversation line this house re-voices. A `static` so the stored
    /// property above stays a one-liner, and because the bootstrap reflects over
    /// stored properties only — a static is invisible to it, which is what we
    /// want for a line table.
    static let talkText: Conversation.Text = {
        var text = Conversation.Text()
        text.noInterest = .naming { "\($0.sentenceCased) looks at it and looks away." }
        return text
    }()

    /// Whether the carriage house has gone up. Rooms and props read this to
    /// describe themselves on the right side of the evening.
    @Latch var blastHappened

    /// Whether Teague is back from the drugstore. The receipt is in his coat
    /// pocket only after he has been out and bought the thing — searching the
    /// coat before ten past six turns up an empty pocket, which is the honest
    /// answer and also the more interesting one.
    @Latch var teagueIsBack

    /// Whether the cellar has told the player once where the light lives.
    @Latch var cellarHintGiven

    /// Whether the patrolman has the wreckage. Both gates that enforce it — the
    /// way in from the yard, and turning the debris over — read this rather than
    /// asking where he is standing, which is how the rest of the engine's demo
    /// games write a creature blocking a way (Zork's troll and cyclops gate on
    /// `trollDefeated` and `cyclopsSubdued`, not on their own placement).
    @Latch var wreckageSealed

    /// Whether the player was standing in the yard when it went up. The
    /// aftermath lands a turn later, by which time they may have walked
    /// somewhere else — and "there is grass in your cuff" has to be about
    /// where they were knocked down, not where they are now.
    @Global var wasInTheYardForTheBlast = false

    /// Whether the player is on their back. True for exactly one turn — the
    /// 5:46 alarm puts them there and the 5:48 fuse stands them up — which is
    /// also the one turn on which "You're already standing." contradicts the
    /// line printed directly above it.
    @Global var knockedFlat = false

    /// Whether the player has been out where the wreckage is since it became
    /// wreckage. The coroner's line credits them with having looked at it, and
    /// he says it to a man who spent the evening in the front hall.
    @Latch var sawTheWreckage

    /// Whether Delphine has declined a question in front of you yet.
    ///
    /// Deliberately not a `Fact`. Facts are what the player has worked out, and
    /// the six of them are the case; this only records that a line has been said
    /// out loud. Its two siblings — which tracked whether Constance and Delphine
    /// had had their one moment about Julian — retired when topic rows gained
    /// `again:`, which does the same job in the table.
    @Latch var delphineHasDeflected

    /// What is left after `properName` does the articles. The six lines that
    /// used to be here only deleted a "the"; these five say something the stock
    /// line doesn't, and the cast happens to be the reason for four of them.
    var text: GameText {
        var text = GameText()
        // `sentenceCased` for the reason given above `talkText`: the phrase
        // arrives rendered, and both of these lines open on it.
        text.greets = .naming {
            "\($0.sentenceCased) \($0.verb("looks", "look")) at you and \($0.verb("does", "do")) not answer."
        }
        text.notTakingOrders = .naming {
            "\($0.sentenceCased) \($0.verb("hears", "hear")) you out and \($0.verb("goes", "go")) on doing exactly what \($0) \($0.verb("was", "were")) doing."
        }
        // X ME is the first thing a player types, and this player has a past.
        // It names the front hall rather than pointing at it, because the line
        // prints in all ten rooms and `text.selfDescription` is a
        // `Line<Nothing>` — handed its subject and nothing else, with no frame
        // to ask which room it is being read in. (#334)
        text.selfDescription =
            "The same man who took statements in that front hall in 1948, four years older."
        // A house of suspects is a house somebody will try to search, or grab.
        text.cantSearchActor = .naming { "You are not putting a hand on \($0) tonight." }
        // Three of them answer to "man" and three to "woman", so this line
        // gets read more often than you would think. The Oxford comma is the
        // house style, not an article workaround.
        text.ambiguous = .naming {
            "Which do you mean: \($0.names.joined(separator: ", or "))?"
        }

        // This game keeps no score, and every ending — the win included — used
        // to close on an engine-voice line saying nothing had been achieved,
        // directly under the paragraph saying it had. The evening is measured
        // in minutes, so the epilogue is too.
        text.scoreLine = .naming {
            "You were in that house for \($0.moves) \($0.moves == 1 ? "turn" : "turns")."
        }

        // The stock stub lines are room-blind and state-blind, and this game
        // spends its evening contradicting them. The bare halves below are true
        // of the house at large; the frames where they still would not be —
        // flat on your back in the yard, the parlour full of armchairs, the
        // carriage house while it is still standing — are rules.
        //
        // Each of these is an assignment and not an `action(…)` row: a closure
        // row is reach-guarded only by the `reach:` it declares itself, and a
        // row that declares none gives up the reach guard, the rendered name,
        // number agreement and the `yourself`/`somebodyElse` guards along with
        // it. A `say:`/`naming:`
        // row can keep all four, but it is still the wrong door here — these
        // verbs already have engine rows, and a row would throw those away for
        // a change of voice. That spelling is for a verb a game *invented* and
        // has nothing but a sentence for; this game's one invented verb,
        // `.accuse`, has a whole ending behind it and stays a closure. (#404)
        //
        // The naming halves are what a bare sentence could not do. A room claim
        // asked about a named thing is wrong twice over — it is a claim about
        // the wrong subject, and it is a claim about a place the player may have
        // walked out of.
        text.stubs.listen = .naming(
            orBare: "The house is doing what a house does, which tonight is not much of anything."
        ) {
            "\($0.sentenceCased) \($0.verb("is", "are")) not making a sound you could take down."
        }
        text.stubs.smell = .naming(
            orBare: "The stove, and the dust a house like this keeps between the wars."
        ) {
            "You get a noseful of \($0), which tells you what you already knew."
        }
        // Never re-skinned until now, so the whole evening — a lit range, an
        // open fire, a flue with the stove's heat in it — answered the engine's
        // "You feel nothing out of the ordinary." Three of those answer for
        // themselves below; this is what is left over, and it reports on the
        // hand rather than on the room.
        text.stubs.touch = .naming(orBare: "You are not going to find it by feeling around for it.") {
            "You put a hand on \($0) and learn nothing a hand can tell you."
        }
        // Was "You go up in this house by going up. It is that kind of house.",
        // which printed against a brick garden wall in the back garden, in a
        // room with no `up` at all. The three flights the house does have take
        // the verb back below, which is also why the bare half asks rather than
        // answers: a bare `climb` in the front hall is one word short of
        // something that works.
        text.stubs.climb = .naming(orBare: "You would have to say what you meant to climb.") {
            "You put a hand on \($0) and think better of it."
        }
        // The bare half is a claim about the whole evening and is answered by
        // `world.before(.stand)` on the evenings it is untrue of. The naming
        // half is a different sentence entirely: `stand on the armchair` is not
        // a man asking whether he is upright.
        text.stubs.stand = .naming(orBare: "You are on your feet, and have been since the streetcar.") {
            "You are not going to be found standing on \($0)."
        }
        text.stubs.sit = "You did not come out on a Tuesday to sit down."
        // A house of witnesses, so the sister lines to the two already
        // re-skinned above want the same voice.
        text.stubs.somebodyElse = .naming {
            "\($0.sentenceCased) \($0.verb("is", "are")) a person, and this is not 1948."
        }

        // The 2026-08-26 round's scope question, answered in the design doc and
        // spent here: the floor covers the verbs a **body in a room** has, and
        // these six are what was left of that list. Every one is about the
        // player — his voice, his legs, his suit, his deadline — because a line
        // about the house is the thing the floor may not say, and a line about
        // a mechanic this game has not got is the invited-act defect running
        // backwards. `dig` and `xyzzy` ask for a mechanic and keep the engine's
        // flat refusal, which for those two is the honest answer. (#334)
        text.stubs.sing = "You keep the singing for the drive home."
        text.stubs.jump = """
            A grown man jumping on the spot is a thing witnesses remember, and you came out here to be the one doing
            the remembering.
            """
        text.stubs.sleep = "You have until ten to seven. After that you can sleep for a week."
        text.stubs.swim = "You have one suit with you and it is the one you are standing in."
        text.stubs.yell = """
            Raise your voice and everybody in earshot starts arranging their story. You do this quietly or you do
            not do it.
            """
        text.stubs.wave = "You keep your hands where people can see them, and still."
        return text
    }

    /// Whether the player is out where the carriage house is — the yard or
    /// what is left of the lab. Three things read it: both aftermath fuses,
    /// which narrate a house from outside it, and the rule that records having
    /// seen the wreckage. Computed rather than stored, so the bootstrap's
    /// reflection walk doesn't take it for an entity, and legal only inside a
    /// rule body, where there is a live frame to ask.
    var playerIsOutBack: Bool {
        player.location == backYard || player.location == carriageHouse
    }

    /// The three levels of the house.
    ///
    /// The blast's two paragraphs are written in doors and breakage going off
    /// *above* and *below* the man listening to them, and that is a claim about
    /// which floor he is standing on. Indoors-or-outdoors was the axis both
    /// bodies branched on, and it is one axis short: nothing gives way below a
    /// man in the cellar, and there are no rooms above one on the landing.
    enum Storey {
        case cellar
        case ground
        case upstairs
    }

    /// Which level the player is on. Asked only from inside the house — both
    /// readers branch on ``playerIsOutBack`` first, which owns the
    /// indoors/outdoors axis — so the yard's answer is never consulted.
    /// Computed, like `playerIsOutBack`, so the bootstrap's reflection walk
    /// doesn't take it for an entity, and legal only inside a rule body.
    var playerStorey: Storey {
        switch player.location {
        case cellar: .cellar
        case landing, study, boardersRoom: .upstairs
        default: .ground
        }
    }

    /// Whether Dr. Pike's hat has come off his head. Showing him the ledger is
    /// what does it — `talk.shows(ledger, to: pike, learning: .notebooksSold)`
    /// — and five sentences turn on it: his description, his listing line, the
    /// hat's own description, its `take` refusal, and Mrs. Kettle's line about
    /// him. Named once so that none of the five can be repaired without the
    /// others, and so that the fact reads as what it is about the man rather
    /// than as what the player has learned.
    ///
    /// The two `again:` strings that mention the hat cannot read it: `again:`
    /// is a `String?` and has no frame to ask in. They are written to a gesture
    /// he has in both halves of the evening instead.
    ///
    /// Computed, like ``playerIsOutBack``, so the bootstrap's reflection walk
    /// doesn't take it for an entity, and legal only inside a rule body.
    var hatIsOff: Bool { talk.knows(.notebooksSold) }

    /// Where somebody was at a given minute, as Mrs. Kettle would say it.
    ///
    /// The lookup is the whole demonstration — see the mechanics contract — and
    /// this only puts the room's name in her mouth rather than in a `let` above
    /// each of her nine interpolations. Lowercasing is a house-style decision
    /// and belongs in one place.
    ///
    /// - Parameters:
    ///   - day: whose evening to read.
    ///   - time: the minute being quoted.
    /// - Returns: the room's name as it goes after "the".
    func room(_ day: Timetable, at time: TimeOfDay) -> String {
        clock.location(of: day, at: time).name.lowercased()
    }

    /// The four minutes Mrs. Kettle's testimony is anchored on, named once so
    /// that a row's gate and the minute it quotes cannot drift apart — the
    /// whole class of defect those gates exist to close. `static` for the same
    /// reason `streetRefusal` is: the reflection walk looks for entities.
    ///
    /// `teagueCameDown` and `sawTeague` are the two crossings she watches from
    /// the stove, and they are not interchangeable: the back stairs and the hat
    /// are the first, and the wordless return from the yard door is the second.
    /// Her row used to describe the first and quote the minute of the second.
    ///
    /// Note what `teagueCameDown` does and does not buy. It gates nothing — it
    /// feeds a room lookup — so it keeps her *room* honest against a schedule
    /// edit and leaves "twenty-four minutes to six" hard-coded in the prose
    /// beside it. That is the whole of C5: a lookup proves the noun it returns
    /// and nothing else in the sentence.
    static let teagueCameDown = TimeOfDay(17, 36)
    static let sawTeague = TimeOfDay(17, 42)
    static let blast = TimeOfDay(17, 46)
    static let afterBlast = TimeOfDay(17, 50)

    /// Both ways out of the front hall refuse in the same words. A `static`
    /// rather than a stored property so the bootstrap's reflection walk, which
    /// looks for entities, doesn't have to step over it.
    private static let streetRefusal = """
        You came out here on a Tuesday because a man wrote you a letter. Walking back down the path now would make
        that the last thing you ever did for him.
        """

    /// The same, for the one flight in the house that is not yours to use. Two
    /// spellings reach it — `up` from the kitchen and `climb back stairs` — and
    /// a shut way refuses in one set of words however it was asked for.
    private static let backStairsRefusal = """
        The back stairs are the household's. A man who came here on a letter goes up the front way, where everybody
        can see him do it.
        """

    /// The patrolman's one rule, in his own words. Two spellings reach it —
    /// `north` out of the yard, and `enter wreckage` or `enter carriage house`
    /// by name — and a way one man has shut refuses in one set of words however
    /// it was asked for. (#334)
    private static let gapRefusal = """
        The patrolman puts an arm across the gap without any particular force in it. "Nobody past me till the
        county man's been."
        """

    // MARK: - Rooms

    let frontHall = Location {
        name("Front Hall")
        description(
            """
            Black and white tile, worn through to the grout along the line people walk. A hat stand with one coat on
            it, a half-moon table with the telephone, and a longcase clock in the corner that keeps better time than
            the household does. The front door is east, the parlour west, the kitchen passage south, and the stairs
            go up.
            """)
    }

    let parlour = Location {
        name("Parlour")
        description(
            """
            Furniture too big for the room and too good to sell, arranged around a cold grate. The lamp is not lit.
            Mrs. Vane does not light it until it is properly dark, and her opinion of when that is differs from
            everyone else's.
            """)
    }

    let kitchen = Location {
        name("Kitchen")
        description(
            """
            Scrubbed pine and a stove that has been going since before you got here. The back stairs come down at
            the far end, which means anyone who uses them comes through here whether they meant to or not. There is a
            drawer under the counter. The hall is north, the yard door west, and the cellar steps go down.
            """)
    }

    /// Unlit on purpose. It is where the case's least convenient piece of
    /// evidence ends up, and it is the room that proves an NPC crossing a dark
    /// room does it in silence.
    let cellar = Location {
        name("Cellar")
        description("Cold, and low enough that you walk it at a stoop. It smells like a cellar.")
        dark
    }

    let backYard = Location {
        name("Back Yard")
    }

    let carriageHouse = Location {
        name("Carriage House")
    }

    let landing = Location {
        name("Upstairs Landing")
        description("A runner going bald down the middle. The study is west, the boarder's room east.")
    }

    let study = Location {
        name("Vane's Study")
        description(
            """
            A desk with a green shade over the lamp, and every drawer standing open. Not ransacked. Searched by
            somebody who fully intended to put it all back.
            """)
    }

    let boardersRoom = Location {
        name("Boarder's Room")
        description(
            """
            A typewriter with a sheet still in it, and a suitcase on the bed packed for a longer trip than anybody
            has mentioned.
            """)
    }

    /// Off the map: no exit leads here and the player never sees it. It is
    /// where Teague is between a quarter to six and ten past, which is the
    /// point — there are questions you can only put to him inside a window.
    let street = Location {
        name("Orange Grove Avenue")
        description("Not a place you get to tonight.")
    }

    // MARK: - What you brought

    /// The `TIME` verb has been reading this since the first turn; it was
    /// simply not in the world. Worn rather than carried, and it stays worn —
    /// the clock is the instrument this case is measured with, and the player
    /// should not be able to put it down.
    ///
    /// Deliberately no `clock` synonym: `examine clock` in the hall has to go
    /// on meaning the longcase clock.
    let watch = Item {
        name("wristwatch")
        adjectives("wrist", "steel", "own")
        // `strap` because the describe says you have replaced it twice. It is
        // also the suitcase's word upstairs, so in that one room the parser
        // asks which, which is the right question. (#334)
        synonyms("watch", "wristwatch", "timepiece", "strap")
        wearable
    }

    // MARK: - The hall

    /// The house's timepiece. The player has a watch, but the clock is what
    /// everyone in this house means when they say a time — so it is the thing
    /// to examine when an account needs checking.
    ///
    /// `corner` because the hall's description puts it in one, and that is the
    /// only corner the room has.
    let hallClock = Item.scenery(
        "longcase clock", adjectives: "longcase", "hall", "grandfather", "tall",
        synonyms: "clock", "case", "corner")

    let telephone = Item.scenery(
        "telephone", adjectives: "black", synonyms: "phone", "receiver", "pad", "notepad",
        description: "A black telephone on a half-moon table, with a pad beside it and nothing written on the pad.")

    let coat = Item {
        name("overcoat")
        adjectives("grey", "gray")
        // "pockets" because both refusals below point the player at them, and
        // a game that names a thing twice and then doesn't know the word for
        // it reads like a bug.
        synonyms("coat", "overcoat", "pocket", "pockets")
        description(
            """
            A grey overcoat on the hat stand, good once and not lately. It is nobody's idea of June wear, which is
            presumably why it is still hanging here.
            """)
        container
    }

    /// Time-stamped 6:05. In this slice it is only a slip of paper; it becomes
    /// the case's hinge once there is somebody to put it in front of. Hidden
    /// until the coat is searched — a receipt you are handed on arrival is not
    /// evidence, it is a signpost.
    let receipt = Item {
        name("drugstore receipt")
        adjectives("drugstore", "paper", "small")
        synonyms("receipt", "slip", "ticket")
        description(
            """
            A register slip from the drugstore on Colorado. One Coca-Cola, five cents, and the time printed along
            the bottom in that smeared purple ink they all use: 6:05.
            """)
        hidden
    }

    /// The nouns the hall's description puts on the page. A room that names a
    /// thing and then doesn't know the word for it reads like a bug, and the
    /// first thing a play-tester typed in this house was `X TILE`.
    let hallFloor = Item.scenery(
        "tiled floor",
        adjectives: "black", "white", "tiled", "checked", "hall",
        synonyms: "tile", "tiles", "tiling", "floor", "grout", "diamond", "diamonds",
        description:
            """
            Black and white, laid in a diamond, and worn through to the grout along the exact line between the front
            door and the stairs. Nobody in this house has gone left or right in years.
            """
    )
    // `hat` as a synonym as well as an adjective: the hall's description
    // names one and a bare `X HAT` has to reach it. Dr. Pike's hat carries
    // the word in the three rooms he stands in, and he is never in here.

    let hatStand = Item.scenery(
        "hat stand",
        adjectives: "oak", "bentwood",
        synonyms: "stand", "hatstand", "rack", "hooks", "hook", "hat",
        description:
            """
            Oak, with six hooks and one coat on it. A house that rents its rooms puts up a stand this size and then
            uses one hook of it.
            """
    )

    let hallTable = Item.scenery(
        "half-moon table",
        adjectives: "half", "moon", "telephone", "hall",
        synonyms: "table", "marble", "ring", "top",
        description:
            """
            Three legs and a marble top, and a ring in the marble where something round used to stand and doesn't now.
            """
    )

    let frontDoor = Item.scenery(
        "front door",
        adjectives: "front", "heavy", "panelled",
        synonyms: "door", "doorway", "fanlight",
        description:
            """
            Heavy, panelled, with a fanlight over it that somebody painted shut a long while ago. It is the way you
            came in.
            """
    )

    let frontStairs = Item.scenery(
        "staircase",
        adjectives: "front", "main", "bare",
        synonyms: "stairs", "staircase", "stair", "banister", "treads", "tread", "rods", "rod", "carpet",
        description:
            """
            Bare treads with the carpet rods still in them and no carpet in the rods. These are the ones a visitor
            uses.
            """
    )

    // MARK: - The parlour

    let parlourFurniture = Item.scenery(
        "furniture",
        adjectives: "heavy", "good", "victorian",
        synonyms: "furniture", "chair", "chairs", "armchair", "sofa", "settee", "suite",
        description:
            """
            Heavy pieces that came out of a bigger house than this one, too good to sell in 1931 and too good to sell
            now. Mrs. Vane's chair is the only one that has taken the shape of a person.
            """
    )

    let grate = Item.scenery(
        "grate",
        adjectives: "cold", "iron", "empty",
        synonyms: "grate", "fireplace", "hearth", "fender", "fire",
        description:
            """
            Swept, laid, and cold. Nothing has been burned in this room in months, in a house where the kitchen stove
            has been going since before you got here.
            """
    )

    let parlourLamp = Item.scenery(
        "standard lamp",
        adjectives: "standard", "unlit", "fringed", "tall",
        synonyms: "lamp", "shade", "fringe", "bulb",
        description:
            """
            A standard lamp with a fringed shade and a bulb that has been in it a while. Mrs. Vane does not light it
            until it is properly dark. It is not properly dark.
            """
    )

    /// Constance's fallback line looks at this. A fallback that names a thing
    /// the game can't show you is the same defect as an unknown word.
    let wallpaper = Item.scenery(
        "wallpaper",
        adjectives: "faded", "papered",
        synonyms: "wallpaper", "roses", "rose", "paper", "rectangle", "patch",
        description:
            """
            Cabbage roses gone the colour of tea, and one rectangle of them a shade lighter than the rest, where
            something used to hang.
            """
    )

    // MARK: - The kitchen and the cellar

    let stove = Item.scenery(
        "stove", adjectives: "iron", "black", synonyms: "stove", "range",
        description: "Cast iron, lit, and putting out more heat than the evening asked for.")

    let drawer = Item.scenery(
        "kitchen drawer",
        adjectives: "kitchen", "counter",
        synonyms: "drawer",
        description: "The drawer under the counter, where a house keeps the things it needs twice a year."
    ) {
        container
        openable
    }

    let flashlight = Item {
        name("flashlight")
        adjectives("dented", "tin")
        // Not "lamp": the parlour, the study and the carriage house each name
        // one, and the flashlight is in the player's hand for most of the
        // evening. A dented tin torch has the weaker claim on the word.
        synonyms("flashlight", "torch", "light")
        description("A dented tin flashlight. Shake it and it rattles, but it lights.")
        lightSource
    }

    /// A workman's glove with the fingers burned, in a cellar nobody has any
    /// business in. The evidence the case turns on, and the reason the
    /// flashlight exists.
    ///
    /// Two channels, because the clue is two facts. `description(…)` is what the
    /// glove *is* and follows it into the player's hands; `firstSight(…)` is
    /// where it was *found*, so it prints in the cellar listing until somebody
    /// touches it and then stops claiming a coal bin the glove is no longer
    /// behind. It used to be one constant, which meant the placement — the
    /// whole of the clue that somebody hid it deliberately — was invisible to a
    /// player who took it before examining it, and false for one who examined it
    /// after.
    let glove = Item {
        name("scorched glove")
        adjectives("scorched", "burned", "canvas", "work")
        // The lining is where the burn stops, which is the whole of the clue. (#334)
        synonyms("glove", "lining", "fingertips")
        firstSight(
            "A scorched glove has been pushed in behind the coal bin, rather than dropped there.")
        description(
            """
            A canvas work glove, left-handed, with the fingertips burned back to the lining. It is a small hand's
            glove.
            """)
    }

    let pineTable = Item.scenery(
        "pine table",
        adjectives: "scrubbed", "deal", "kitchen",
        synonyms: "table", "board", "counter", "pine", "deal", "grain",
        description:
            """
            Deal, scrubbed pale over so many years that the grain stands up out of it. Mrs. Kettle's evening is laid
            out along it in the order she means to use it.
            """
    )

    /// The reason anybody in this house can be placed anywhere: they come down
    /// these and land in front of the one person who never stops looking.
    let backStairs = Item.scenery(
        "back stairs",
        adjectives: "back", "narrow", "servants", "boxed",
        synonyms: "stairs", "staircase", "stair",
        description:
            """
            Narrow, boxed in, and they turn twice on the way down. You would hear somebody on them from anywhere in
            this room, and so would she.
            """
    )

    /// The same staircase, from the bottom. Delphine's 6:26 arrival names it in
    /// the cellar — "comes down the cellar steps" — and ``cellarSteps`` is
    /// declared in the Kitchen, so the word left scope at the exact moment the
    /// prose used it. An item is in one room and a staircase joins two, so the
    /// two ends are two declarations. (#334)
    let cellarStepsBelow = Item.scenery(
        "cellar steps",
        adjectives: "cellar", "stone", "worn",
        synonyms: "steps", "stairs", "stair",
        description:
            """
            Eight of them, stone, going up into the light from the kitchen. From down here you can see the dish worn
            into each one, and that nobody has swept them in a while.
            """
    )

    /// What comes down when the carriage house goes up. The aftermath declares
    /// it settled on every flat top in the house, and the word answered in one
    /// room — the cellar, where it belongs to the coal bin and has nothing to do
    /// with tonight. It arrives in the room the sentence is read in, and where
    /// that room is the cellar the parser asks which dust is meant, which is the
    /// right question rather than a defect. (#334)
    let blastDust = Item.scenery(
        "fallen plaster",
        adjectives: "fallen", "fine", "grey", "gray",
        synonyms: "plaster", "dust", "ceiling",
        description:
            """
            Plaster and eighty years of ceiling, come down as a powder and lying now on every flat top in the room.
            You can write in it with a finger, and somebody will, before the night is out.
            """
    ) {
        hidden
    }

    /// Shares the word "stairs" with the back stairs on purpose. A room with
    /// two flights in it should ask which one you meant.
    // `switch` because the description says there isn't one, and a player
    // who reads that and types `X SWITCH` is owed the sentence back rather
    // than a shrug.
    let cellarSteps = Item.scenery(
        "cellar steps",
        adjectives: "cellar", "stone", "worn",
        synonyms: "steps", "stairs", "stair", "switch",
        description:
            """
            Stone, dished in the middle from use, going down into the dark. There is no switch at the top of them.
            """
    )

    let yardDoor = Item.scenery(
        "yard door",
        adjectives: "yard", "back", "glazed", "kitchen",
        synonyms: "door",
        description:
            """
            Half-glazed, with a worn place at knee height where it has been pushed open by people carrying things.
            """
    )

    /// Named in the glove's own description, which made it the most
    /// conspicuous missing noun in the house.
    // `dust` is the one that hurt most: the search refusal below ends "the
    // dust is the interesting part", and the smoothed dust is how the
    // player reads that something was hidden back there.
    let coalBin = Item.scenery(
        "coal bin",
        adjectives: "coal", "plank", "wooden",
        synonyms: "bin", "coalbin", "coal", "dust",
        description:
            """
            A plank bin with three winters of coal dust in it and no coal. The dust on the floor behind it has been
            disturbed and then smoothed over, which takes longer than not doing it.
            """
    )

    // MARK: - The yard and the lab
    // The scorch and the worn path are both things the grass describes, and
    // both are read off it. `half-circle` tokenizes to `half` + `circle`,
    // so the adjective is what makes the printed phrase typeable. (#334)

    let dryGrass = Item.scenery(
        "dry grass", adjectives: "dry", "brown", "long", "scorched", "half",
        synonyms: "grass", "lawn", "yard", "ground", "path", "circle", "scorch")

    /// The building from outside it. The room is `carriageHouse`; this is what
    /// the player is looking at from the yard, facing north.
    ///
    /// `door` because its own description names one from the yard side, and
    /// `gap` because the patrolman's refusal puts an arm across one. The lamp
    /// is its own item: it stops existing at 5:46 and this one doesn't.
    let carriageHouseOutside = Item.scenery(
        "carriage house", adjectives: "carriage", "brick", "old",
        synonyms: "house", "shed", "lab", "laboratory", "workshop", "building", "door", "doors", "gap", "doorway")

    /// The light the yard's pre-blast description is written around — "with its
    /// lamp burning and its door ajar" — and the reason a player looking north
    /// across the grass can see anything at all. It reads host state, so it is
    /// here rather than in ``Fixtures``.
    let labLamp = Item.scenery("lamp", adjectives: "tin", "shaded", "yard", synonyms: "light", "bulb")

    let toolRack = Item.scenery(
        "tool rack", adjectives: "tool", "iron", "wall",
        synonyms: "rack", "tools", "tool", "nail", "nails", "board", "outline", "pencil")

    let cot = Item.scenery(
        "cot", adjectives: "army", "canvas", "folding",
        synonyms: "cot", "bunk", "bed", "blanket", "ticking", "frame")

    /// The kitchen stove's flue, running up through the corner past the end of
    /// the bench where the can is sitting. The mechanism, in plain sight, from
    /// the first turn.
    let stovePipe = Item.scenery(
        "stove pipe", adjectives: "stove", "tin", "hot",
        synonyms: "pipe", "stovepipe", "flue", "chimney", "corner", "tin")
    // The wall's own post-blast line names what the ivy is out-performing. (#334)

    let gardenWall = Item.scenery(
        "garden wall", adjectives: "garden", "low",
        synonyms: "wall", "walls", "brick", "bricks", "ivy", "courses", "mortar")
    // Julian works at it while he talks, and his replies name both tools. (#334)

    let workbench = Item.scenery(
        "workbench", adjectives: "long", "scarred",
        synonyms: "bench", "workbench", "vice", "vise", "scorch", "stub", "clamp", "file")

    /// The coroner's answer, sitting in plain sight where the stove's heat can
    /// reach it. It goes up with the carriage house.
    let can = Item {
        name("sealed can")
        adjectives("sealed", "paper", "unmarked")
        synonyms("can", "tin")
        description(
            """
            A paper-wrapped can about the size of a coffee tin, sealed and unlabelled, sitting on the bench end
            nearest the stove pipe. Whatever is in it, that is not where it goes.
            """)
    }

    /// What the carriage house becomes. Hidden until the blast puts it there,
    /// and off limits once the patrolman is standing over it — the case will
    /// not be solved by sifting.
    ///
    /// It carries the words its own description and the yard's prose use for
    /// it: `roof` and `slates` and `timber` are what the blast puts in the
    /// grass, and `body` is the one thing the patrolman will admit is in there.
    let debris = Item.scenery(
        "wreckage",
        adjectives: "burned", "burnt", "charred",
        description:
            """
            Roof slates, black timber, and a smell with chemistry in it. If the evening has an answer, some of it is
            in there, and none of it is coming out tonight.
            """
    ) {
        synonyms("wreckage", "debris", "rubble", "ruins", "roof", "slates", "slate")
        // `soot` is what the search refusal says you get to the elbow for
        // your trouble, and the wreckage is the thing it comes off. (#334)
        synonyms("timber", "timbers", "body", "soot")
        hidden
    }

    /// What is still alight in the yard afterwards. Three separate lines look
    /// at it — Delphine's presence line, Mrs. Vane's arrival, the patrolman's —
    /// and until now the yard did not know the word, while the parlour, where
    /// nothing is burning, answered to it through the cold grate.
    ///
    /// Revealed by `clock.blast` rather than placed hidden-and-forgotten,
    /// because before 5:46 there is nothing in this garden to look at.
    let yardFire = Item.scenery(
        "fire",
        adjectives: "burning", "orange", "small",
        synonyms: "flames", "flame", "blaze", "smoke", "burning",
        description:
            """
            Going quietly in three or four places where the roof came down, in the
            unhurried orange way of a fire with nothing left to want. Nobody has thought
            to put it out and nobody is going to.
            """
    ) {
        hidden
    }

    /// The shell, from inside. The room's own paragraph calls it somebody's
    /// workshop and somebody else's chapel and then puts its roof in the yard,
    /// and none of those was a word the room knew.
    // Post-blast it is "open sky above all of it", and the shell is what the
    // sky is being seen through. (#334)
    let labShell = Item.scenery(
        "walls", adjectives: "brick", "bare", "scorched",
        synonyms: "wall", "workshop", "chapel", "roof", "rafters", "shell", "beams", "sky"
    ) {
        plural
    }

    /// The side door from inside, which Julian's presence line and Teague's
    /// arrival both name. The yard side is `carriageHouseOutside`; this one
    /// reads `blastHappened`, so it is here rather than in ``Fixtures``.
    let labDoor = Item.scenery(
        "side door", adjectives: "small",
        synonyms: "doorway", "gap")

    let julian = Actor {
        name("Julian Vane")
        properName
        // `son` and `boy` because his mother and the cook both call him one,
        // and he is standing at his bench while they do it.
        adjectives("julian", "mr", "mister")
        synonyms("vane", "julian", "man", "son", "boy")
        description(
            """
            Forty-one and looks it from the side. Shirtsleeves, ink on two fingers, and the particular calm of a man
            who has decided that whatever is wrong is now somebody else's to prove.
            """)
        firstSight("Julian Vane is at the bench with his back to the door.")
    }

    // MARK: - The household

    /// Her description and her presence line are both rules rather than
    /// traits: the first because the blast changes her, the second because she
    /// spends six minutes of the evening out of her chair and a woman in the
    /// back garden is not in her chair with the lamp unlit.
    let constance = Actor {
        name("Mrs. Vane")
        properName
        adjectives("mrs", "missus", "old", "constance")
        synonyms("vane", "constance", "mother", "woman")
    }

    let delphine = Actor {
        name("Delphine Marsh")
        properName
        adjectives("delphine", "miss", "young")
        synonyms("marsh", "delphine", "woman", "painter", "shirt", "cuff", "paint")
        description(
            """
            Thirty-four, in a man's shirt with paint on the cuff. She looks back at you a beat longer than most
            people do, and it is not a challenge. She is taking a reading.
            """)
    }

    /// Described by a rule for the same reason Constance and Mrs. Kettle are:
    /// the sentence that makes him — the most helpful man in a house where
    /// somebody has died — is a claim about the blast, and he is examinable
    /// from 5:38, six minutes before there is a death to notice.
    let teague = Actor {
        name("Howard Teague")
        properName
        adjectives("howard", "mr", "mister")
        synonyms("teague", "howard", "boarder", "man")
        firstSight("Howard Teague is here, being helpful.")
    }

    let pike = Actor {
        name("Dr. Pike")
        properName
        // `doctor` as a synonym as well as an adjective. He is the only member
        // of this cast with no role-noun — Teague answers to "boarder", Mrs.
        // Kettle to "cook" — and three people in this house call him the doctor.
        adjectives("dr", "aldous")
        synonyms("pike", "aldous", "man", "doctor", "visitor")
        // He is in the parlour, the yard and the study across the evening, so
        // the hat is described by how long it has been on rather than by which
        // side of a door he is standing on. Both channels are rules rather than
        // traits, because there is one moment in the evening when it comes off
        // — see `pike.describe` and `pike.presence` in `rules`. (#334)
    }

    /// Described by a rule: the line that makes her — she looked at it and went
    /// back to work — is a thing you can only say about a woman who has had a
    /// wreckage to look at.
    let kettle = Actor {
        name("Mrs. Kettle")
        properName
        adjectives("mrs", "missus", "iris", "cook")
        synonyms("kettle", "iris", "cook", "housekeeper", "woman")
        firstSight("Mrs. Kettle is here, keeping busy.")
    }

    /// Unscheduled, and stays that way — scenery with a topic table rather
    /// than a sixth timetable. He is why the player cannot dig the answer out
    /// of the debris, and he knows exactly one useful thing.
    let patrolman = Actor {
        name("patrolman")
        // `car` is his: the radio car arrives in the same sentence he does and
        // is never anywhere the player can walk to.
        adjectives("young", "police")
        synonyms("patrolman", "officer", "policeman", "police", "cop", "car", "cruiser")
        description(
            """
            Young enough to stand at attention beside a burned-down building. He has the wreckage, his orders, and a
            notebook with everyone's name in it, and he is keeping all three.
            """)
        firstSight("A patrolman is posted at the wreckage, keeping everybody out of it.")
    }

    // MARK: - Upstairs

    let runner = Item.scenery(
        "runner",
        adjectives: "worn", "threadbare", "turkey",
        synonyms: "runner", "carpet", "rug",
        description:
            """
            Turkey pattern, gone to string down the middle where everybody walks and perfectly good along both edges.
            """
    )

    let studyLamp = Item.scenery(
        "desk lamp",
        adjectives: "green", "shaded", "brass", "reading",
        synonyms: "lamp", "shade",
        description:
            """
            Brass, with a green glass shade of the kind meant to keep the light off everything but the page. It is
            switched off. Whoever went through these drawers did it without turning it on.
            """
    )

    let sheet = Item.scenery(
        "sheet",
        adjectives: "typed", "half", "foolscap",
        synonyms: "sheet", "page", "story",
        description:
            """
            Half a page of a sea story: a destroyer, weather, and a man on a bridge who has just noticed something.
            It stops in the middle of the word *torpe*.
            """
    )

    /// Named by Teague's half past six arrival — "sits on the end of the bed,
    /// and does not put the light on" — and by nothing else in the house. The
    /// room declared no lamp, so the word either failed outright or bound the
    /// flashlight in the player's own pocket, and the second answer is the
    /// worse of the two: it replies as though the room had one.
    ///
    /// It shares the word with the flashlight, which is the arrangement the
    /// Back Yard has had all along — `labLamp` answers to `light` there while
    /// the flashlight is in the player's hand — so the parser asks which, and
    /// that is the right question rather than a defect.
    // `cord` was added by `9caa400` and `chain` was not, in the commit whose
    // job was closing an unanswerable noun on this same object. `shade`
    // because the description says there is none, and that sentence is the
    // right answer to somebody asking. (#334)
    let ceilingLight = Item.scenery(
        "ceiling light",
        adjectives: "ceiling", "electric", "bare",
        synonyms: "light", "bulb", "fixture", "cord", "chain", "shade",
        description:
            """
            A bulb on a cord with a pull chain, and no shade on it. The chain has been wiped where a hand goes.
            """
    )

    let bed = Item.scenery(
        "bed",
        adjectives: "iron", "made", "single",
        synonyms: "bed", "bedstead", "mattress",
        description:
            """
            Made, and made properly, with the corners squared. Navy the first time around and it never comes off.
            """
    ) {
        surface
    }

    /// The room is a paragraph about this desk, and the standing-open drawers
    /// are the whole of what the room has to say. It was the one piece of study
    /// scenery with no description of its own, so all three of `X DESK`,
    /// `X DRAWERS` and `SEARCH DESK` withheld it and answered with the engine's
    /// shrug instead.
    let desk = Item.scenery(
        "desk",
        adjectives: "writing", "oak",
        synonyms: "desk", "drawer", "drawers", "paper", "papers",
        description:
            """
            Oak, and too good for the room it ended up in. Every drawer is standing open
            to the same depth, and the papers in them are square to the fronts. Whoever
            went through this desk had time, and knew that having time was the one thing
            he must not leave any sign of.
            """
    ) {
        // The arrangement is the clue, so the noun cannot simply be deleted from
        // the description; the desk answers for what is lying in it. Both
        // numbers, because the splitter is exact and a player types either.
        // (#334)
        surface
    }

    let ledger = Item {
        name("ledger")
        adjectives("green", "cloth")
        synonyms("ledger", "book", "accounts", "pages", "page", "dates")
        description(
            """
            A green cloth accounts book kept in a small hand. Most of it is the ordinary bookkeeping of a man with
            no money. The last four pages are a list of dates against page numbers, and page numbers are not money.
            """)
    }

    let letters = Item {
        name("bundle of letters")
        adjectives("lodge", "tied")
        synonyms("letters", "letter", "bundle", "correspondence", "string", "hands")
        description(
            """
            A dozen letters in three different hands, tied with grocer's string. They arrange meetings, they argue
            about money, and they use a vocabulary that would look very bad read aloud in a courtroom and means
            almost nothing in a parlour. Somebody has read them recently; the string is tied the wrong way round.
            """)
    }

    let typewriter = Item.scenery(
        "typewriter",
        adjectives: "portable", "royal",
        synonyms: "typewriter", "machine",
        description:
            """
            A portable with a sheet still in it, stopped mid-sentence in the middle of a word. Whatever took him away
            from it, he did not expect it to take long.
            """
    )

    /// One of the game's three character tells, and it was declared `container`
    /// with nothing in it — so `SEARCH SUITCASE` answered "The suitcase is
    /// empty" to a question three sentences of prose had answered the other
    /// way, and deleted the tell doing it. Scenery with a voiced refusal
    /// instead, on the overcoat's model: it is a boarder's packed case in a
    /// boarder's rented room, and `TAKE ALL` used to lift it while he stood
    /// there being helpful.
    let suitcase = Item.scenery(
        "suitcase", adjectives: "brown", "packed",
        synonyms: "suitcase", "case", "bag", "luggage", "strap", "buckle", "corners",
        description: "Brown, scuffed at the corners, and packed. The strap is buckled. It has been packed a while.")

    // MARK: - The evening, written down

    // These five timetables are the case. Everything the household later says
    // about where it was is checked against them rather than against prose —
    // `clock.location(of:at:)` reads the same data that drove the movement, so
    // a schedule edit cannot leave a lie standing by accident.
    //
    // Computed rather than stored because a stored property initializer cannot
    // see `self`, and these have to name the rooms above.

    /// The boarder's evening, and the only one that goes near the lab. Down
    /// the back stairs at 5:36, into the carriage house at 5:38, back through
    /// the kitchen at 5:42 where Mrs. Kettle is standing over her pot, out the
    /// front door at 5:44 — and off the map until ten past six.
    var teagueDay: Timetable {
        Timetable(stops: [
            Stop(at: TimeOfDay(17, 30), in: boardersRoom),
            // A `Stop(departure:)` prints in the room being left and nowhere
            // else, so it is written for somebody watching him go rather than
            // for somebody hearing him through a wall. The overheard version is
            // the `arrival:` beside it, which prints in the kitchen. (#334)
            Stop(
                at: TimeOfDay(17, 36), in: kitchen,
                departure: "Teague puts his hat on and goes out to the back stairs.",
                arrival: "Teague comes down the back stairs with his hat already on."),
            // The Back Yard lies between these two and narrated neither of
            // them: the kitchen said he let himself out the yard door, the
            // carriage house said he put his head round it, and the grass in
            // between said nothing at all, twice. A player who follows him out
            // of the kitchen stands in the one room on the route that did not
            // know he went past.
            //
            // `perform:` with `say(_:from:)` rather than a `backYard` stop of
            // its own. A stop is the documented idiom and is wrong here on
            // arithmetic — the clock samples even minutes only, so a yard stop
            // has to take one off either leg, and `sawTeague` is anchored on
            // the end of the second. This way the crossing's third line sits
            // beside the two it belongs to, fires on the same turn they do, and
            // costs nothing on a turn nobody is watching.
            Stop(
                at: TimeOfDay(17, 38), in: carriageHouse,
                departure: "Teague lets himself out the yard door.",
                arrival: "Teague puts his head round the carriage house door and says something short."
            ) {
                say(
                    "Teague comes past you across the grass with his hat on and does not stop.",
                    from: backYard)
            },
            Stop(
                at: TimeOfDay(17, 42), in: kitchen,
                departure: "Teague comes back out of the carriage house, not hurrying.",
                arrival: "Teague comes back through the kitchen and says nothing to anybody."
            ) {
                say(
                    "Teague comes back across the grass, not hurrying, and goes in past you.",
                    from: backYard)
            },
            // These two used to be one sentence in the wrong place: the 5:44
            // stop carried an *arrival* string whose content was a departure,
            // and the 5:46 stop that actually takes him off the map carried
            // nothing at all. Since the daemon moves him after the player's
            // action, he stood in the hall for the whole of the 5:46 turn
            // wearing his `firstSight`, in a room he had been narrated leaving.
            Stop(
                at: TimeOfDay(17, 44), in: frontHall,
                departure: "Teague goes through towards the front of the house, patting a pocket.",
                arrival: "Teague comes through from the kitchen passage, already talking about cigarettes."),
            Stop(
                at: TimeOfDay(17, 46), in: street,
                departure: "Teague says the drugstore shuts at six, and the front door goes behind him."),
            Stop(
                at: TimeOfDay(18, 10), in: frontHall,
                arrival: "The front door goes. Teague is back, with a paper bag and a great deal to say."
            ) {
                $teagueIsBack.trips()
            },
            Stop(
                at: TimeOfDay(18, 30), in: boardersRoom,
                departure: "Teague goes up, saying he needs to sit down.",
                arrival: "Teague comes in, sits on the end of the bed, and does not put the light on."),
        ])
    }

    /// The mother's evening: the parlour, six minutes in the yard after the
    /// blast, and the parlour again.
    var constanceDay: Timetable {
        Timetable(stops: [
            Stop(at: TimeOfDay(17, 30), in: parlour),
            Stop(
                at: TimeOfDay(17, 48), in: backYard,
                departure:
                    "Mrs. Vane puts both hands on the arms of her chair and gets up, and takes her time doing it.",
                arrival: """
                    Mrs. Vane comes out as far as the step and stops there. She does not call his name. She looks at
                    the fire the way you would look at a bill you had been expecting for years.
                    """),
            // The mirror of Teague's: departure only, so a player who
            // deliberately waited in the parlour to watch her come back got the
            // crossing as a silent difference between two room listings. The
            // contract asks for one crossing the player can witness and one
            // they can miss; this was one they had positioned themself for and
            // still missed.
            Stop(
                at: TimeOfDay(17, 54), in: parlour,
                departure: "Mrs. Vane goes back inside without having said anything at all.",
                arrival: """
                    Mrs. Vane comes in from the passage, sits down, and puts her hands back on the arms of the chair
                    where they were.
                    """),
        ])
    }

    /// The cook's evening: her kitchen, the yard, her kitchen. She is the one
    /// person here whose account will match the schedule.
    var kettleDay: Timetable {
        Timetable(stops: [
            Stop(at: TimeOfDay(17, 30), in: kitchen),
            Stop(
                at: TimeOfDay(17, 48), in: backYard,
                departure: "Mrs. Kettle goes out the yard door, and the pot goes on being stirred by nobody.",
                arrival: """
                    Mrs. Kettle comes out drying her hands and does not stop drying them. "Oh, the boy," she says,
                    once, and then does not say it again.
                    """),
            Stop(
                at: TimeOfDay(18, 0), in: kitchen,
                departure: "Mrs. Kettle goes back to her kitchen, on the grounds that somebody has to.",
                arrival: "Mrs. Kettle comes back in, washes her hands, and gives the pot a stir it does not need."
            ),
        ])
    }

    /// The partner's evening: the yard when it happens, then the study, then
    /// the cellar — where the dark makes her the one person whose movements
    /// the player can genuinely lose.
    var delphineDay: Timetable {
        Timetable(stops: [
            Stop(at: TimeOfDay(17, 30), in: backYard),
            Stop(
                at: TimeOfDay(18, 2), in: study,
                departure: "Delphine goes inside.",
                arrival: "Delphine comes into the study and starts on the desk drawers."),
            // The arrival line is written even though the cellar is unlit, so
            // that the dark is doing the hiding rather than the prose being
            // absent. A player standing down there with the flashlight on
            // sees her; a player standing down there without it does not.
            Stop(
                at: TimeOfDay(18, 26), in: cellar,
                // Her 6:02 stop pins the printing room to the study for the
                // rest of the evening, and the study has a desk, drawers and a
                // lamp in it and no stair, so the gesture is one she carries
                // out of the room. The `arrival:` keeps the steps, because the
                // cellar has them. (#334)
                departure: "Delphine goes out and down, and does not take a light.",
                arrival: "Delphine comes down the cellar steps and stops when she sees you."),
        ])
    }

    /// The visitor's evening: the parlour, the yard, and then the study, where
    /// what he wants is.
    var pikeDay: Timetable {
        Timetable(stops: [
            Stop(at: TimeOfDay(17, 30), in: parlour),
            Stop(
                at: TimeOfDay(17, 48), in: backYard,
                departure: "Dr. Pike is out of the room and into the passage before you have decided to move.",
                arrival: """
                    Dr. Pike arrives in the yard holding his hat against his chest. He gets within thirty feet of the
                    heat and no further, and his lips move on a word he does not let out.
                    """),
            Stop(
                at: TimeOfDay(18, 14), in: study,
                departure: "Dr. Pike goes back into the house.",
                arrival: "Dr. Pike lets himself into the study and is not pleased to find company."),
        ])
    }

    // MARK: - Composition

    /// The scenery that exists only so the prose's nouns have something to
    /// answer to. See ``Fixtures``.
    let fixtures = Fixtures()

    var content: GameContents {
        clock
        talk
        fixtures
    }

    var verbs: [SyntaxRule] {
        [.accuse]
    }

    /// The accusation is the deadline's teeth: a wrong name ends the run. The
    /// deputy coroner does not argue — you spent your credibility, and the
    /// stamp comes down anyway. This is the default: the right name is a
    /// `before` rule on Constance, in the rules block.
    var actions: [IntentAction] {
        action(.accuse) {
            guard let accused = command.directObject else { return }
            try require(
                !accused.isPlayer,
                else: "The coroner would take the name down. Give him a better one.")
            try require(accused.isActor, else: "The record wants a name, and that is not one.")
            if !blastHappened {
                try reply("There is nothing to accuse anybody of. Not yet.")
            }
            say(
                """

                He hears you out. Then he writes *accidental* in the box marked cause, and the case is a page in a
                drawer in a building in Los Angeles.
                """)
            try end(won: false)
        }
    }

    /// The five rounds, and the evening's three fixed points. Everything in
    /// the house moves except the three alarms, and those are what the player
    /// is racing.
    var timers: [TimedEvent] {
        clock.schedule(teague, named: "teague.day", teagueDay)
        clock.schedule(constance, named: "constance.day", constanceDay)
        clock.schedule(kettle, named: "kettle.day", kettleDay)
        clock.schedule(delphine, named: "delphine.day", delphineDay)
        clock.schedule(pike, named: "pike.day", pikeDay)

        // 5:46. The inciting event, and the reason there is a case at all.
        clock.at(TimeOfDay(17, 46), named: "clock.blast") {
            $blastHappened.trips()
            can.vanish()
            julian.vanish()

            // The wreckage lands in the yard, which is where every sentence
            // about it is written from: the yard's description, the settling
            // fuse, Delphine looking at it, the patrolman posted over it. It
            // used to be revealed here and moved six minutes later by
            // `clock.radioCar`, which left three turns in which the yard named
            // a thing that was not in the room and `X WRECKAGE` answered with
            // the line reserved for a noun that isn't there. Moving it here is
            // still unobservable, because nobody survives this turn standing in
            // the carriage house.
            debris.reveal()
            debris.move(to: backYard)
            yardFire.reveal()

            // Standing in the carriage house when it goes up is a way to end
            // the evening, though not the intended one.
            if player.location == carriageHouse {
                try die(
                    """
                    Vane says "hold this a moment" and you never learn what. The bench, the roof, and the better part
                    of the garden wall arrive in the yard ahead of you.
                    """)
            }

            wasInTheYardForTheBlast = player.location == backYard
            knockedFlat = wasInTheYardForTheBlast

            if wasInTheYardForTheBlast {
                say(
                    """

                    There is no moment in which it is about to happen. The carriage house comes apart. There is no
                    bang, particularly — more the sound of a door slamming in a cave — and then the ground hits you
                    in the back and you work out, after a moment, that you are lying down. Slates come out of the sky
                    and go into the grass edge-first. Twenty feet of the garden wall lies down with you. The heat
                    arrives last and all at once and takes the hair off the back of your hand.
                    """)
            } else {
                // The one clause of the indoor paragraph that is about a floor
                // rather than about a house — and, like the rest of it, noun-free:
                // a room that cannot answer `x roof` has no business printing the
                // word.
                let breakage =
                    switch playerStorey {
                    case .cellar: "Above you a long run of breakage starts and finishes"
                    case .ground: "Below you a long run of breakage starts and finishes"
                    case .upstairs: "Below you a long run of breakage starts and finishes, floor after floor of it"
                    }

                // This paragraph prints in six rooms and can name nothing that
                // lives in only one of them. It used to inventory the crockery,
                // the shelf, the plaster, the ceiling, the sash and the pane,
                // none of which any room could produce when asked for it. What
                // survives is the part that is true everywhere indoors: a sound,
                // and a house going quiet.
                say(
                    """

                    Somewhere out behind the house something goes off with a flat, unimpressive thump, and
                    everything in the place shivers at once and then is still. Whatever you are standing on comes up
                    an inch and puts itself back. Something lets go above you and comes down slowly and greyly
                    afterwards. \(breakage), and after that the house is quieter than a house ought to be.
                    """)
            }

            // Placed after the death check above, so a player who was standing
            // in the lab never schedules an aftermath they aren't alive for.
            startFuse("blast.after")
        }

        // The turn after. From the yard you are getting up off the grass; from
        // indoors you are finding out what a house sounds like when everybody
        // in it stops talking at the same moment.
        //
        // Fuses rather than alarms on purpose: the beat is relative to the
        // blast, not to a wall-clock time, and the mechanics contract pins the
        // count of load-bearing alarms at three. A fuse is decorative by
        // construction and doesn't touch that count.
        fuse("blast.after", after: 1) {
            // What happened to the player follows the player: a man who was
            // knocked flat in the yard and then walked into the kitchen still
            // has grass in his cuff. What is happening in a room stays in it.
            //
            // Those are two axes and this fuse used to read only the first, so
            // a player who was indoors at 5:46 and stepped out on the next turn
            // got the house narrated at him from the middle of the lawn — doors
            // going above and below a man standing on grass. `blast.settling`
            // eleven lines down already keeps them apart; so does this now.
            knockedFlat = false

            if wasInTheYardForTheBlast {
                say(
                    """

                    You get up. Your ears are holding one high thin note that has nothing to do with the evening.
                    There is grass in your cuff and grit on your teeth.
                    """)
            }

            if playerIsOutBack {
                say(
                    """

                    The dust is coming down out of the air slowly, the way it does indoors, and there is nothing
                    indoors about any of this. Behind you the house is emptying itself into the garden: a door,
                    another door, somebody taking the stairs at a run.
                    """)
            } else {
                // Two doors and a staircase, placed relative to the man hearing
                // them. This is the clause that made the fuse a floor short: the
                // house has three levels, and only the middle one has a door
                // above it and a door below it.
                let doorsGoing =
                    switch playerStorey {
                    case .cellar: "a door goes above you, and another one above that"
                    case .ground: "a door goes above you, and another one below"
                    case .upstairs: "a door goes close by, and another one below"
                    }

                say(
                    """

                    The house holds still for a count of three. Then \(doorsGoing), and the stairs take somebody at
                    a run, and the yard door bangs and does not come back — and by the end of it the rooms you can
                    hear are empty and everybody who was in them is out on the grass. Dust comes along behind all of
                    it and settles on everything with a flat top.
                    """)

                // And it is a thing, in the room the sentence was read in.
                // `blastDust` says why it is one and where it goes. (#334)
                blastDust.reveal()
                blastDust.move(to: player.location)
            }

            // The one thing only this turn can say about her: she did not go
            // down when it went. Her presence line carries the rest of the
            // evening, so this beat has to be about the moment, not the pose.
            // Said *from* her, which is the same question the two-room guard
            // this used to carry was asking the long way round.
            say(
                """

                Delphine Marsh did not go down when it went. She did not even put a hand out.
                """,
                from: delphine)
            startFuse("blast.settling")
        }

        // And the second, which is the sound a building makes while it stops
        // being one. Two independent things decide how it reads: where the
        // player is standing decides where the noise comes from, and whether
        // they were knocked flat decides whether they have a ringing ear for it
        // to step down. Indoors at sixty feet through two walls, nobody's ears
        // are singing, so the note has no business in that sentence.
        fuse("blast.settling", after: 1) {
            let source = playerIsOutBack ? "Something in the wreckage" : "Something out at the back"
            say(
                wasInTheYardForTheBlast
                    ? """

                    \(source) lets go and settles, and the note in your ears steps down one. It will be there
                    tomorrow.
                    """
                    : """

                    \(source) lets go and settles, and the house hears it and holds still for it, and then goes back
                    to whatever a house does on a night like this.
                    """)
        }

        // 5:52. The radio car. Not one of the evening's three fixed points —
        // an errand between them — and deliberately not the turn the deadline
        // lands on the page either. He takes names and volunteers nothing;
        // what downtown told him is his to give and the player's to ask for.
        // The exposition lives in his topic table, which is what "learned, not
        // given" has to mean if it is going to mean anything.
        clock.at(TimeOfDay(17, 52), named: "clock.radioCar") {
            // He stands on the yard side of the gap, which is where a man
            // keeping people out of a building stands. The wreckage is already
            // out there — the blast put it in the grass six minutes ago — so
            // all he brings is himself and the rule that nobody gets past him.
            patrolman.move(to: backYard)
            $wreckageSealed.trips()

            // A player standing in it when he arrives is the first person he
            // puts out of it. Anything else would have him post himself at a
            // door with somebody already inside, which is not what posting is.
            if player.location == carriageHouse {
                say(
                    """

                    A radio car pulls up out front. A patrolman comes through the house, takes your name and writes
                    it down, and walks you out of the wreckage with two fingers and no argument. Then he posts
                    himself where the door used to be, with you on the other side of him.
                    """)
                arrive(at: backYard)
                return
            }
            say(
                player.location == backYard
                    ? """

                    A radio car pulls up out front, and a patrolman comes through the house and out to the wreckage.
                    He takes names, all of them, yours included, writes each one down, and posts himself where the
                    door used to be. After that he has nothing to say, and looks at the fire instead.
                    """
                    : """

                    A car door goes out front. A patrolman works through the house taking names, yours included, and
                    goes out back to stand at the wreckage. He does not say what happens next, and nobody in this
                    house asks him.
                    """)
        }

        // 6:20. A voice from the lab's night desk for a player standing beside
        // the telephone, and eleven rings for one who is only near enough to
        // hear them. Near enough is the rooms off the hall and the three at the
        // top of its stairs — not the cellar, which is under the kitchen behind
        // a shut door, and not the yard or the carriage house, which are
        // outside a closed house on a February evening. Written inline rather
        // than hoisted into an `Earshot`: one sound, one sentence, one site.
        clock.at(TimeOfDay(18, 20), named: "clock.telephone") {
            say(
                """

                The telephone rings. A man who does not give his name says he is the night desk up at the lab,
                that Dr. Pike signed out a car this afternoon and has not signed it back in, and that he would
                rather you heard it from him. Then he hangs up, having heard something in his own voice he did
                not care for.
                """, from: frontHall)
            say(
                """

                The telephone starts ringing in the front hall. It rings eleven times. Nobody in this house is
                answering telephones tonight.
                """, from: parlour, kitchen, landing, study, boardersRoom)
        }

        // 6:50. The deadline. The county man writes down what he is given,
        // and tonight he is being given nothing.
        // It was the only one of the game's timed events with no branch on
        // where the player has been, so "rather less time than you did" was
        // said to a man who never left the front hall and to a man sitting at
        // the bottom of a pitch-black cellar. The ending is right as a loss;
        // the clause is the one thing in it that named something they had
        // not done, and it stung most for the player who most deserved it.
        clock.at(TimeOfDay(18, 50), named: "clock.coroner") {
            let atTheWreckage =
                sawTheWreckage
                ? "He looks at the wreckage for rather less time than you did."
                : "He goes out to the back and looks at what is left of it, which is more than you managed."
            say(
                """

                The county man comes up the path at ten to seven, and he is not in a hurry, because nobody has given
                him a reason to be. \(atTheWreckage) Then he writes *accidental* in the box marked cause, and the
                whole of tonight becomes a page in a drawer in a building in Los Angeles.
                """)
            try end(won: false)
        }
    }

    var rules: Rules {
        // The coat is a container with the case's hinge in it, not luggage.
        // Both refusals point at the pocket, because the pocket is the puzzle.
        // The guard lets `take receipt from coat` through.
        coat.before(.take) {
            guard command.directObject == coat else { return }
            try refuse(
                """
                It isn't yours and the hall isn't private. Leave it on the stand. The pockets are another question.
                """)
        }

        coat.before(.wear) {
            try refuse("It is June, and it is not your coat.")
        }

        // Going through the pockets is what turns the receipt up. Searching a
        // coat in somebody else's hall is the sort of thing the player should
        // have to decide to do.
        // Before, not after: the default action would otherwise report the
        // pockets empty and then the rule would contradict it. And nothing is
        // there to find until Teague has been out and come back — a receipt
        // stamped 6:05 cannot be in a pocket at half past five.
        coat.before(.lookIn) {
            guard teagueIsBack, !receipt.isRevealed else { return }
            receipt.reveal()
            try reply("In the inside pocket there is a slip of register paper, folded once.")
        }

        // Rooms that read differently on the two sides of 5:46.
        backYard.describe {
            blastHappened
                ? """
                Dry grass, and a garden wall that is now shorter at the north end than the south. What is left of the
                carriage house is standing in pieces, and some of it is still burning quietly because nobody has
                thought to stop it.
                """
                : """
                Dry grass and a low brick wall that used to be taller. The carriage house stands at the north end
                with its lamp burning and its door ajar.
                """
        }

        // The arrival line that named this fixture also advertises the verb —
        // "does not put the light on" invites the player to — and the stock
        // answer to that invitation is "You can't turn that on," which is a
        // room denying what its own prose just offered.
        //
        // It refuses in the game's voice instead of becoming a `lightSource`.
        // A switchable bulb would be state Teague's 6:30 arrival cannot read:
        // `Stop(arrival:)` is one `String`, fixed where the timetable is
        // written, so a player who had already pulled the chain would be told
        // he did not put on a light that was on. That is this issue's own
        // defect, installed while fixing it.
        // PULL is on the list because the description hands the player a pull
        // chain and then the stub floor answered "The ceiling light doesn't
        // budge." — the same room denying its own prose, one verb over. (#334)
        ceilingLight.before(.turnOn, .turnOff, .pull) {
            try refuse("You leave Mr. Teague's light alone. It is his room, whatever else is true about him.")
        }

        // The study lamp's own description asserts a switch state and then
        // draws a deduction from it, so TURN ON is the next thing typed. It
        // refuses rather than works: how the room was lit while it was being
        // searched is evidence, and evidence the player changed is not
        // evidence. (#334)
        studyLamp.before(.turnOn, .turnOff) {
            try refuse(
                """
                You leave the switch where you found it. How this room was lit while somebody went through it is one
                of the few things the room still has to say, and a man who works the switch has taken that away from
                himself.
                """)
        }

        // Both the parlour's description and the lamp's own say it is not lit
        // and say who decides when it will be. Neither of them says the player
        // may. (#334)
        parlourLamp.before(.turnOn, .turnOff) {
            try refuse(
                """
                It is not your lamp and it is not your idea of properly dark. In this house that decision belongs to
                Mrs. Vane, and she has not made it yet.
                """)
        }

        carriageHouse.describe {
            blastHappened
                ? """
                The roof is in the yard. Down one side there is the black stub of a bench, and down the other there
                is not much worth naming. It is quieter in here than it should be.
                """
                : """
                Somebody's workshop and somebody else's chapel. A long scarred bench down one side under a rack of
                tools, a cot down the other, and the stove pipe from the house running up through the corner, which
                is a thing you notice and then stop noticing.
                """
        }

        // The one noun in the house that is making a sound you could take
        // down, answering the re-skinned stub line that says it isn't. (#334)
        hallClock.before(.listen) {
            try reply(
                """
                It ticks the way a clock ticks when the same person has wound it on the same day of the week for
                thirty years. You could time a statement by it, and before the evening is out you may have to.
                """)
        }

        hallClock.describe {
            // Reads the clock's own format, so the house clock and the
            // player's watch can never disagree about how to say a time.
            "The clock says \(clock.now.formatted(clock.format)). It has the confident tick of a clock that is right."
        }

        watch.describe {
            // Same source as the longcase clock, and the sentence about
            // setting it says in fiction why the two can never disagree. They
            // must not: every alibi in this house is a time, and a watch that
            // ran fast would make the case unmeasurable by the one instrument
            // the player owns.
            """
            Steel, on a strap you have replaced twice. You set it by the longcase clock on your way through the hall,
            out of a habit from a job you don't have any more, and it says \(clock.now.formatted(clock.format)).
            """
        }

        // DROP, PUT ON and PUT IN each take a worn thing off first, so
        // refusing DOFF alone would leave three ways round it.
        watch.before(.doff) {
            try refuse("You would put it straight back on. Tonight is a night for knowing the time.")
        }

        watch.before(.drop, .putIn, .putOn) {
            try refuse("It has been on that wrist since 1943 and it is staying there.")
        }

        // The hall's front door is not latched, and "You can't open that" is
        // the wrong answer for a door that isn't.
        frontDoor.before(.open) {
            try reply(
                """
                It isn't latched. Mrs. Vane does not lock her front door in the afternoon, which is a thing you would
                have told her about if tonight were an ordinary night.
                """)
        }

        // Unbuckling a stranger's case in his own room while he is downstairs
        // being helpful is a thing the player should have to decide to do, and
        // then not get to do. Both refusals are in the same voice as the
        // overcoat's, which is the house rule for other people's property.
        // Where he is comes off the timetable, not off the sentence: he is out
        // the front door at 5:46 and not back until ten past six, and the
        // refusal used to put him in the house for the whole of it.
        suitcase.before(.take) {
            let owner =
                teague.isIn(street)
                ? "a man who has stepped out and will want it when he gets back"
                : "a man who is somewhere in this house"
            try refuse(
                """
                It is packed, it is heavy, and it belongs to \(owner). Leave it where he put it. That it is packed at
                all is the interesting part.
                """)
        }

        suitcase.before(.lookIn, .open) {
            try reply(
                """
                The strap is buckled and you leave it buckled. A boarder who has packed for a longer trip than
                anybody has mentioned has told you the only thing this case had to say.
                """)
        }

        // The can is the coroner's answer sitting in plain sight, and it was
        // takeable in the first five turns — which put a static description of
        // a bench sixty feet away into the front hall, and then had the blast
        // `vanish()` it out of the player's hands with no line of prose. The
        // refusal cures both, because a can that cannot be picked up is a can
        // that is still on the bench when the stove reaches it.
        can.before(.take) {
            try refuse(
                """
                You put a hand on it and take the hand off again. It is somebody's work, it is sealed, and it is
                sitting where somebody meant it to sit. Ask him about it at six.
                """)
        }

        // The description's point is the count, and SEARCH answered "You find
        // nothing of interest in the pot." over the top of it. (#334)
        fixtures.pot.before(.lookIn) {
            try reply(
                """
                Supper, and a lot of it, with a ladle standing up in the middle. The interesting part of this pot is
                the arithmetic, and you have that already.
                """)
        }

        // Unsealing it is the more obvious move than pocketing it, and it
        // answered "You can't open that." to a description whose last sentence
        // is about what is inside. (#334)
        can.before(.open) {
            try refuse(
                """
                It is sealed, and it is sealed by somebody who meant it to stay that way. Ask him about it at six,
                and try not to be holding it when he tells you.
                """)
        }

        // Not a container — the glove stays loose on the cellar floor — but
        // looking behind it is the obvious move and deserves an answer.
        //
        // MOVE and PUSH are the other obvious move, and two separate sentences
        // in this room say something went in behind it, so the stock "You can't
        // move that." was the cellar denying its own clue. It answers where the
        // clue is rather than repeating the search. (#334)
        coalBin.before(.lookIn) {
            try reply("Nothing in it but the dust, and the dust is the interesting part.")
        }
        coalBin.before(.push) {
            try reply(
                """
                It comes off the wall an inch and no further, and everything worth knowing about it is on the floor
                behind it rather than in it.
                """)
        }

        // Left-handed, burned to the lining, and cut for a hand smaller than
        // the player's — so trying it on is the first thing a man who takes
        // statements does with it, and "You can't wear that." threw the
        // deduction away. (#334)
        glove.before(.wear) {
            // Stage 4's `notHolding` never runs once a `before` rule has
            // answered, and "you get two fingers of it on" is false of a glove
            // still on the cellar floor. Falling through keeps the line honest.
            guard glove.isHeld else { return }
            try refuse(
                """
                You get two fingers of it on and stop. It was cut for a smaller hand than yours, which is the one
                thing about it you did not have to put it on to learn.
                """)
        }

        // The kitchen's description names it, its own names the worn place
        // where it gets pushed, and both answered in the engine's voice. It is
        // scenery on an open way, not a door with a state. (#334)
        yardDoor.before(.open, .close, .push) {
            try reply(
                """
                The door is not what is in your way tonight. It goes when somebody goes west through it carrying
                something, which is what the worn place at knee height is.
                """)
        }
        // And ENTER walks, because a description entirely about people going
        // through a door should not answer "You can't get into the yard door."
        //
        // A rule rather than the `door` trait and `kitchen.west(backYard, via:)`,
        // which is the deeper spelling and the wrong one here: it would give
        // this door an open and a shut state, and the evening is written around
        // a door nobody shuts — Teague lets himself out of it, Mrs. Kettle goes
        // out of it, and the blast bangs it. A gate no prose can close is a
        // gate the fiction has to keep explaining. ENTER on the carriage
        // house's side door, from inside, walks to the same yard.
        for way in [yardDoor, labDoor] {
            way.before(.board) {
                try enter(backYard)
                try handled()
            }
        }

        // The play-tester went down in the dark, got the pitch-black line, and
        // never found the flashlight. Said once: a player who ignores it is
        // making a choice, and a player who reads it twice is being nagged.
        //
        // `afterEachTurn` rather than `onEnter`, which runs *before* the room
        // is described and would put the hint above "It is pitch black."
        cellar.afterEachTurn {
            guard !flashlight.isLit, $cellarHintGiven.trips() else { return }
            say(
                flashlight.isHeld
                    ? "There is a flashlight in your hand and it is switched off."
                    : """
                    You could stand here all evening and it would be exactly this useful. There is a drawer under the
                    counter in the kitchen, and houses like this keep a light in it.
                    """)
        }

        // Where the wreckage is, and therefore what the coroner is entitled to
        // say the player looked at. Both rooms count: the lab is open for the
        // three turns between the blast and the radio car.
        world.afterEachTurn {
            if blastHappened, playerIsOutBack { $sawTheWreckage.trips() }

            // The aftermath says the dust is on every flat top, which is a claim
            // about the house and not about one room, so the item has to be
            // wherever the claim is being read. Placing it once in the room the
            // fuse fired in answered the noun there and nowhere else, which is
            // the same defect one room over. It is `scenery`, so no listing
            // changes as it goes. (#334)
            if blastDust.isRevealed {
                let dustRoom = playerIsOutBack ? frontHall : player.location
                if !blastDust.isIn(dustRoom) {
                    blastDust.move(to: dustRoom)
                }
            }
        }

        // Being knocked flat is one turn long; having been knocked flat lasts
        // the evening. The stub says "and have been since the streetcar", which
        // is a claim about the whole evening, so the second arm outlives the
        // first — and reads the flag that outlives it.
        // The bare verb's second arm is about being upright, so it only
        // answers `stand` and `stand up` — `stand on the armchair` names
        // something to stand on and is the stub's question, not this one.
        // The knocked-flat arm answers first and regardless of an object,
        // though: a man face down in the grass can't comply with "stand on
        // the wall" either, and that's the more urgent fact about the turn.
        world.before(.stand) {
            guard wasInTheYardForTheBlast else { return }
            if knockedFlat {
                try reply(
                    """
                    You get an elbow under you and stop there. Whatever went off has not finished with the evening yet,
                    and the grass is as good a place as any to find that out from.
                    """)
            }
            guard command.directObject == nil else { return }
            try reply(
                """
                You are upright. That was not true earlier this evening, when the carriage house put you on your
                back, and there is still grass in your cuff.
                """)
        }

        // The three flights the house has got. A staircase that answers CLIMB
        // with a refusal is a room advertising the verb its own map denies, so
        // each of these does what its own exit does — `enter(_:)` and not
        // `arrive(at:)`, because the fiction is that the player walked and
        // because the exit describes the far room as an entry.
        frontStairs.before(.climb) {
            try enter(landing)
            try handled()
        }
        cellarSteps.before(.climb) {
            try enter(cellar)
            try handled()
        }
        // The cellar steps are declared at both ends, and the bottom end
        // climbs back up to the kitchen. `climb down X` and `climb X` are one
        // intent, so the stub row's words in `verbPhrase` tell them apart.
        cellarStepsBelow.before(.climb) {
            try require(command.verbPhrase != "climb down", else: "From here the steps go up.")
            try enter(kitchen)
            try handled()
        }
        // The one flight that refuses, and it refuses in the words `up` already
        // uses — the same principle a shut door goes by, and the same constant.
        backStairs.before(.climb) { try refuse(Fulminate.backStairsRefusal) }

        // TOUCH over the three hot things in the game. The stock line — "You
        // feel nothing out of the ordinary." — was the engine's until now, and
        // a lit range is exactly the frame it cannot survive.
        stove.before(.touch) {
            try reply(
                """
                Cast iron with a fire under it. You take the hand back before you have finished deciding to.
                """)
        }
        stovePipe.before(.touch) {
            try reply(
                blastHappened
                    ? "Cold, now, and gritty, and bent about forty degrees out of true."
                    : """
                    You get about a second of it. Whatever the kitchen is burning, all of it comes up this pipe and
                    goes past the end of that bench.
                    """)
        }
        yardFire.before(.touch) {
            try reply(
                """
                You get near enough to find out you do not want to be. Nobody is going to get closer to it tonight.
                """)
        }

        // Its own description ends "Nobody has thought to put it out and nobody
        // is going to", which is a sentence that names the act in order to
        // refuse it — and then the engine refused it again, in its own voice.
        // (#334)
        yardFire.before(.turnOff) {
            try refuse(
                """
                With what? There is nothing out here to fight it with and nobody who wants the job. It goes out when
                it has finished, and not before.
                """)
        }

        // A lit range is the first thing the kitchen says about itself, and the
        // flue off it is how the evening's heat reaches a sealed can sixty feet
        // away — so every verb a lit stove invites landed on the stock line.
        // (#334)
        stove.before(.turnOff, .turnOn, .open) {
            try refuse(
                """
                You leave the range where it is. It has been lit since somebody started supper, it is Mrs. Kettle's
                to manage, and a man who damps down a cook's fire learns nothing and is shown the path.
                """)
        }

        // Only the pre-blast half is an invitation: "forgets the rest" is the
        // description asking somebody to do it for him. Afterwards the sentence
        // has to say why there is no switch left to work.
        labLamp.before(.turnOff, .turnOn) {
            try refuse(
                blastHappened
                    ? "It went out when the wall it was screwed to stopped being a wall."
                    : """
                    It is burning over a door across sixty feet of grass with a man working under it. You are not
                    going to walk over there and reach past him to save a bulb.
                    """)
        }

        // The room is built out of armchairs and has a seventy-one-year-old
        // woman sitting in one of them, so "There's nothing comfortable to sit
        // on." is the one place the re-skinned line is still false.
        parlour.before(.sit) {
            try refuse(
                """
                There is a chair here for every person this house used to hold. Mrs. Vane is in the only one that
                has taken anybody's shape, and you did not come to keep her company.
                """)
        }

        // Thirty feet from a building the game has just said took the hair off
        // the back of your hand — and, before that, thirty feet from a building
        // with its lamp on. Both arms exist because both are outdoors, and the
        // stub floor's bare halves are about the house.
        backYard.before(.listen) {
            try reply(
                blastHappened
                    ? """
                    What is left of the carriage house is ticking as it cools, and finding its level a piece at a time,
                    and none of it is in any hurry either.
                    """
                    : """
                    A street of houses at dinner time, and under it somebody at a bench in the carriage house, working
                    at something small enough to need both hands.
                    """)
        }

        backYard.before(.smell) {
            try reply(
                blastHappened
                    ? """
                    Burnt timber, and under it something sharper that gets into the back of your throat and stays there.
                    It is not a smell that came out of a stove.
                    """
                    : """
                    Dry grass and ivy, and under them a thin chemical edge coming down the yard from the carriage
                    house.
                    """)
        }

        // The bare halves of `listen` and `smell` are claims about the house,
        // and two rooms the player can stand in are not the house. The carriage
        // house is a detached outbuilding — same defect as C11's, one room over
        // — and the cellar has no stove in it and says so.
        cellar.before(.smell) {
            try reply(
                """
                Cold earth and whitewash, and the flat air of a room with another room on top of it. Nothing has
                been cooked down here in fifty years.
                """)
        }
        // The yard's twin, and the frame the round did not sight: the carriage
        // house is a detached outbuilding, so "The house is doing what a house
        // does" and "The stove, and the dust a house like this keeps between
        // the wars" are both false of a man standing inside it. Same defect as
        // C11's, one room over.
        carriageHouse.before(.listen) {
            try reply(
                blastHappened
                    ? """
                    Quieter in here than it should be. Somewhere in the quiet a piece of metal ticks as it lets go of
                    the heat.
                    """
                    : """
                    The stove pipe ticks as the kitchen feeds it. Under that, the house, thirty feet off across the
                    grass.
                    """)
        }

        carriageHouse.before(.smell) {
            try reply(
                blastHappened
                    ? """
                    Burnt tar and burnt cloth, and under both of them the sharp one. That last is what a chemist
                    would ask you about.
                    """
                    : """
                    Hot tin, machine oil, and something underneath the two of them that is neither. Vane works in
                    here with the door shut.
                    """)
        }

        dryGrass.describe {
            blastHappened
                ? """
                Brown grass with roof slates standing up out of it edge-first, and a scorched half-circle running out
                from where the carriage house door used to be.
                """
                : """
                Brown by the middle of June and not cut since. There is one path worn through it, from the kitchen
                door to the carriage house, and only that one.
                """
        }

        carriageHouseOutside.describe {
            blastHappened
                ? """
                Three walls, and the third one is being generous about it. The roof is in the grass between you and
                what is left.
                """
                : """
                Brick below, board above, and a set of double doors somebody stopped using twenty years ago in favour
                of the small one at the side. There is light in it and a smell of the stove.
                """
        }

        toolRack.describe {
            blastHappened
                ? "The rack is on the ground and most of the tools are not on the rack."
                : """
                Every tool on its own nail, with a pencil outline on the board behind it so a man can see at a glance
                what is missing. Nothing is missing.
                """
        }

        cot.describe {
            blastHappened
                ? "The frame, and a smell of burnt ticking."
                : """
                An army cot with a blanket folded square on the end of it. Somebody sleeps out here often enough to
                keep it made.
                """
        }

        stovePipe.describe {
            blastHappened
                ? """
                Three lengths of it in the grass. At the end that used to run past the bench, the tin is scorched
                bright down one side.
                """
                : """
                Tin, coming up out of the corner and out through the roof, carrying the kitchen stove's heat past this
                end of the bench. You would not keep a hand on it.
                """
        }

        gardenWall.describe {
            blastHappened
                ? """
                Four courses of brick where there were nine, and the missing five are distributed across the grass.
                The ivy is holding up what is left of it rather better than the mortar was.
                """
                : "Low brick, and losing an argument with the ivy."
        }

        labLamp.describe {
            blastHappened
                ? """
                In the grass with everything else, and the bulb somehow whole. There is light enough out here
                tonight without it.
                """
                : """
                A bulb in a tin shade over the side door, burning at half past five in June because the man inside
                works to the bench and forgets the rest.
                """
        }

        workbench.describe {
            blastHappened
                ? "Charcoal in the shape of a bench."
                : """
                Tools laid out in the order a careful man uses them, and a scorch mark near the vice that is older
                than tonight.
                """
        }

        labDoor.describe {
            blastHappened
                ? "There is no door now, only a gap in the brick where it hung, and the yard through it."
                : "The small side door onto the yard. Julian works with his back to it."
        }

        labShell.describe {
            blastHappened
                ? """
                Brick to waist height on three sides and open sky above all of it. The roof went into the yard in
                one piece and came apart when it landed.
                """
                : """
                Brick below and board above, with the rafters showing and a roof on top of them that has kept twenty
                years of weather out of a room nobody was supposed to be praying in.
                """
        }

        // The room made the standing-open drawers load-bearing, so searching
        // the desk has to hand them over rather than reporting nothing of
        // interest. `before`, because the stock line would otherwise print
        // first and be contradicted.
        desk.before(.lookIn) {
            try reply(
                """
                You go through what is in them, which is a man's whole paper life and nothing that does not belong
                in a desk. Somebody has done this before you, to the same depth, in the same order.
                """)
        }

        // The patrolman's one job. Some of the answer is literally in the
        // debris, which is why nobody gets to sift it. Before he arrives you
        // get six minutes with it and it gives you nothing, which is the more
        // useful lesson.
        // MOVE is on the list because the reply below advertises turning it
        // over — so "You can't move that." was the wreckage refusing the exact
        // act its own answer to SEARCH describes. (#334)
        debris.before(.lookIn, .push) {
            if wreckageSealed {
                try reply(
                    "\"Best keep back from there,\" the patrolman says, and puts a shoulder where you were going.")
            }
            try reply(
                """
                You turn over what the heat will let you touch and get soot to the elbow for it. Whatever the answer
                is, it is not the kind you sift out.
                """)
        }

        // Both nouns for the building take the exit `north` takes, and refuse
        // in the patrolman's own words once he has it. Why, on `gapRefusal`.
        // (#334)
        for way in [carriageHouseOutside, debris] {
            way.before(.board) {
                if wreckageSealed { try refuse(Fulminate.gapRefusal) }
                try enter(carriageHouse)
                try handled()
            }
        }

        // MARK: The household, described

        // Shock, from a quarter to six to the end, and her shock looks like
        // nothing at all. She is not grieving like a woman surprised by a
        // death.
        constance.describe {
            blastHappened
                ? """
                Seventy-one, upright, flat, terribly still. She is holding still the way a woman holds still when she
                is doing arithmetic.
                """
                : """
                Seventy-one, upright in a chair that has taken the shape of her. She has the stillness of someone who
                stopped expecting anything some years ago and has been managing on the arrangement since.
                """
        }

        // Six minutes of her evening are spent out of that chair, and the
        // presence line has to know it.
        constance.presence {
            constance.isIn(parlour)
                ? "Mrs. Vane is in her chair with the lamp unlit."
                : "Mrs. Vane is on the step and no further, watching it burn."
        }

        // She can only be looking at the fire while she is out where it is. At
        // 6:02 she is at the study drawers and at 6:26 she is down the cellar
        // in the dark, and a woman described as watching a fire from the coal
        // cellar is the same defect as a woman in her chair in the garden.
        delphine.presence {
            switch (blastHappened, delphine.isIn(backYard)) {
            case (false, _): "Delphine Marsh is here, not doing much."
            case (true, true): "Delphine Marsh is on her feet with her arms at her sides, looking at the fire."
            case (true, false): "Delphine Marsh is here, not looking at you."
            }
        }

        // The helpfulness is the constant; the thing worth noticing about it is
        // not. Before a quarter to six there is no death in this house to
        // notice it against, and saying there is front-runs the game's own
        // reveal — the telephone at twenty past six — by forty minutes.
        teague.describe {
            let tell =
                blastHappened
                ? "which is a thing worth noticing about a house where a man has just died"
                : "and nobody this evening has given him anything to be helpful about"
            return """
                Fifty-six, Navy the first time around, in a jacket that was pressed this morning by somebody. He is
                the most helpful person in this house, \(tell).
                """
        }

        kettle.describe {
            blastHappened
                ? """
                Sixty-two, and the only person here who has looked at the wreckage and then gone back to what she was
                doing. She misses nothing and says most of it.
                """
                : """
                Sixty-two, and she has stood in this kitchen longer than the boarder has had his room and longer than
                the son has had his shed. She misses nothing and says most of it.
                """
        }

        // The hat is the whole of him until the ledger, and then it is the
        // whole of him the other way round. See `hatIsOff`. (#334)
        pike.describe {
            hatIsOff
                ? """
                Fifty, with the hat in his hand at last, which is its own admission: he kept it on all evening on the
                reasoning that taking it off would mean he had arrived somewhere. He would like very much to be back
                up the arroyo.
                """
                : """
                Fifty, and he has not had the hat off since he came, because taking it off would mean he had arrived
                somewhere. He would like very much to be back up the arroyo.
                """
        }

        // An actor's listing line prints on every look, forever, so this is the
        // sentence a player sees most often and the last one anybody thought to
        // check. A verifier named it and nobody filed it.
        pike.presence {
            hatIsOff
                ? "Dr. Pike is standing about with the hat in his hand."
                : "Dr. Pike is standing about with his hat on."
        }

        // A `refuse` string is a constant in exactly the way a `description` is,
        // and this one asserted where the hat was: *It is on his head*. It lives
        // here rather than beside its two siblings in `Fixtures` because it is
        // the only one of the three that reads a fact. (#334)
        fixtures.pikeHat.before(.take) {
            try refuse(
                hatIsOff
                    ? """
                    It is in his hands, and he has neither put it down nor offered it to anybody, which are the only
                    two things that would make it yours.
                    """
                    : """
                    It is on his head, and nothing about the way he is wearing it suggests he is waiting to be asked
                    for it.
                    """)
        }

        // The band is a thing you can only see once the hat is off, so the
        // examine text gains a detail at the same minute it loses a claim.
        fixtures.pikeHat.describe {
            hatIsOff
                ? """
                Grey felt, blocked stiff, and a size that was right for him some years ago. It is in his hand now,
                and the band has gone dark where it sat.
                """
                : """
                Grey felt, blocked stiff, and a size that was right for him some years ago. It has not been off his
                head since he came, on the reasoning that taking it off would mean he had arrived somewhere.
                """
        }

        // MARK: The interrogation

        // Opening lines. Every way of saying hello — GREET, HELLO, TALK TO,
        // `delphine, hello` — arrives here, so the player never has to guess
        // which word this game wanted.
        talk.greeting(
            of: julian,
            again: "\"Mm,\" he says, to the clamp.",
            reply: "\"You're early,\" he says to the bench. \"That's all right. Nothing's early enough.\"")
        // Her presence rule has always known that six minutes of her evening are
        // spent out of that chair. Her greeting did not, and said them to a
        // cold grate one room and one wall away from where she was standing.
        talk.greeting(
            of: constance,
            again: "Mrs. Vane has already said the one word she means to say to you."
        ) {
            try reply(
                """
                "Yes," says Mrs. Vane, to no question, and goes on looking at
                \(constance.isIn(parlour) ? "the grate" : "the fire").
                """)
        }
        talk.greeting(
            of: delphine,
            again: "\"We've met,\" she says, without unfolding her arms.",
            reply: "She looks at you a beat longer than she needs to. \"You'd be the letter,\" she says.")
        talk.greeting(
            of: teague,
            again: "\"Still here,\" he says, pleased about it.",
            reply: """
                "Teague," he says, and has your hand before you have offered it. "Anything you need in this house,
                you come to me."
                """)
        talk.greeting(
            of: pike,
            again: "The hat comes down a degree, which is the whole of it.",
            reply: "\"Pike.\" He does not give you the hat, the hand, or the rest of the name.")
        talk.greeting(
            of: kettle,
            again: "\"You'll want something to do,\" she says. \"I haven't got it.\"",
            reply: "\"You'll be the one he wrote to.\" She does not stop what she is doing. \"He said.\"")
        talk.greeting(
            of: patrolman,
            again: "\"Sir.\" Exactly as before, and no more of it.",
            reply: "\"Sir.\" He has your name in the notebook already and no further use for you.")

        // The one place following somebody is worth more than the engine's
        // honest refusal. The core verb searches a single exit deep, and
        // Teague's 5:38 crossing goes kitchen → carriage house, which is two:
        // so the game buys the pursuit itself, and only as far as the yard,
        // because that is genuinely as far as you can see him go.
        teague.before(.follow) {
            guard player.location == kitchen, teague.isIn(carriageHouse) else { return }
            say("(after Teague, out through the yard door)")
            arrive(at: backYard)
            try reply("Teague is across the grass and into the carriage house before you are off the step.")
        }

        // Julian is askable for the first eight turns, and only there — the
        // blast takes him out of scope, so the table needs no gate. A player
        // who spends the opening with the victim learns things a player who
        // wanders the garden does not.
        talk.topics(
            of: julian,
            fallback: "\"Later,\" he says, without turning round. \"You'll have all of it after six.\"",
            again: "\"You had that off me.\" He does not turn round. \"Six o'clock.\""
        ) {
            topic(
                "letter", "lab", "break in", "intruder", "somebody",
                reply: """
                    "Nothing taken." He lets that sit. "A thief takes. A man who takes nothing is coming back."
                    """)
            topic(
                "six", "appointment", "show", "tonight",
                reply: """
                    "At six." He nods at the bench. "You'll want to be sitting down for it, and I want better light
                    than this."
                    """)
            topic(
                "delphine", "marsh",
                reply: """
                    "Delphine keeps her own counsel." He tightens a clamp. "It was the counsel I liked first."
                    """)
            topic(
                "teague", "boarder", "howard",
                reply: """
                    "Howard borrows things. They come back a little different." He almost smiles. "Most things don't
                    come back at all."
                    """)
            topic(
                "pike", "arroyo", "notebooks", "fired", "associations",
                reply: """
                    "They let me go over the company I keep, and now they send a man out about the company I kept."
                    He files at something small. "The notebooks are mine. Tell Pike I said so."
                    """)
            topic(
                "mother", "constance",
                reply: """
                    "My mother thinks this place took something from her." He sets the file down. "She's not wrong.
                    We disagree about what."
                    """)
        }

        // Constance's table is nearly all refusals until the glove — every
        // investigative habit the player owns slides off a seventy-one-year-old
        // woman in an unlit parlour, which is why she is the answer.
        // No `fallback:` on the table. Hers named the parlour wallpaper and was
        // the most-printed of her three flat strings, so it is a rule below
        // instead — the same shape Delphine's deflection already uses.
        talk.topics(
            of: constance,
            again: "\"I have answered that.\" She has not moved at all."
        ) {
            // The lie. Note it matches her timetable exactly: the timetable is
            // where she was seen, and the can was placed before half past five.
            // `perform:` rather than `reply:` because for six minutes of the
            // evening she says it in the back garden, where there is no grate.
            topic(
                "evening", "parlour", "alibi", "where",
                unless: .constanceBroke,
                again: "\"I have answered that.\" She has not moved at all."
            ) {
                try reply(
                    """
                    "I have been in the parlour all evening." She says it
                    \(constance.isIn(parlour) ? "to the cold grate" : "without turning round"), in the voice of a
                    woman reading a timetable.
                    """)
            }
            // The confession is reachable in the back garden: `talk.shows` puts
            // no room or time on the glove, so a player who lights the cellar
            // early can break her on the step, where "in this chair since" is
            // false of the sentence and of the woman saying it.
            topic(
                "evening", "parlour", "alibi", "where",
                knowing: .constanceBroke
            ) {
                let sinceThen =
                    constance.isIn(parlour)
                    ? "I have been in this chair since"
                    : "I did not get out of it again until the noise"
                try reply(
                    """
                    "I went out before you came. He was in the house at his supper." Her hands are still. "I put it
                    where the heat would find it and I came back to my chair, and \(sinceThen)."
                    """)
            }
            // Before 5:46 the question means something else entirely, and the
            // row used to answer "My son is dead in the garden" from turn one.
            topic(
                "julian", "son",
                unless: .constanceBroke,
                when: { !blastHappened },
                reply: "\"Julian is in the shed.\" She says it the way you would say the weather.")
            // And afterwards she is allowed one moment before she settles into
            // the sentence she will use for the rest of the evening.
            // `perform:` for the same reason the alibi row above is: the chair
            // is in the parlour and she is on the back step for three turns of
            // the evening, which is exactly when a player is most likely to
            // ask her this.
            topic(
                "julian", "son",
                unless: .constanceBroke,
                again: "\"My son is dead in the garden.\" That is all she has on the subject."
            ) {
                let hands =
                    constance.isIn(parlour)
                    ? "Her hands go back to the arms of the chair and stay there."
                    : "Her hands close on each other and stay that way."
                try reply(
                    """
                    She takes a moment to find you, as though the question had come from another room. "My son," she
                    says. Then nothing, for long enough that you consider asking it again. "He is dead in the
                    garden." \(hands)
                    """)
            }
            // The unlit lamp is the parlour's. In the back garden the only lamp
            // is the one burning on the lab wall, so the gesture goes to the
            // shed she has just named instead.
            topic(
                "julian", "son",
                knowing: .constanceBroke
            ) {
                let lookingAt =
                    constance.isIn(parlour)
                    ? "She looks at the lamp she has not lit."
                    : "She looks at what is left of it."
                try reply(
                    """
                    "That shed had him twenty years before it killed him." \(lookingAt) "I meant to take it back. I
                    believed he had gone out."
                    """)
            }
            topic(
                "lab", "carriage house", "workshop", "shed",
                unless: .constanceBroke,
                reply: "\"I never went into it.\" It has the finish of a sentence said many times.")
            topic(
                "glove", "cellar",
                knowing: .constanceBroke,
                reply: "\"It is my glove,\" she says. \"You knew that when you carried it up the stairs.\"")
            topic(
                "teague", "boarder",
                knowing: .teagueLied,
                reply: """
                    "Mr. Teague told me Julian had gone out." She folds her hands. "So you see it mattered, what he
                    said. It mattered more than he will ever let himself work out."
                    """)
        }

        // Her fallback, which is the line she gives most often and therefore
        // the one that most needed to know which room she is in. `topics` stays
        // quiet when nothing matches and it has no `fallback:`, so this rule —
        // declared after the table — is what answers.
        constance.before(.ask, .tell) {
            guard command.topic != nil else { return }
            try reply(
                constance.isIn(parlour)
                    ? "Mrs. Vane looks past you at the wallpaper."
                    : "Mrs. Vane looks past you at the end of the garden.")
        }

        // Everything about Delphine invites the wrong conclusion, and the
        // table lets the player reach it before the letters retire it.
        talk.topics(
            of: delphine,
            again: "\"You've had that from me.\" She doesn't look round."
        ) {
            // Her lie — that she doesn't know what's in the letters.
            topic(
                "letters", "lodge", "correspondence", "bundle",
                unless: .delphineCleared,
                reply: "\"Julian kept letters. Men keep letters.\" She shrugs. \"I wouldn't know what's in them.\"")
            topic(
                "letters", "lodge", "correspondence", "bundle",
                knowing: .delphineCleared,
                reply: """
                    "They argue about money and dress it in robes." She almost laughs, and doesn't. "The neighbors
                    would be so disappointed."
                    """)
            topic(
                "desert", "rites", "sunday",
                reply: """
                    "We went out for the air," she says, and gives you the first half of a phrase, and waits. You
                    know the second half. You keep it.
                    """)
            // She was standing in the yard when it happened and had nothing to
            // say about it, so the question fell to her fallback and read like
            // the parser had failed.
            // "Out here" is a word about the room it is said in. She is in the
            // study from 6:02 and the cellar from 6:26, and the deixis has to
            // follow her indoors.
            topic(
                "yard", "garden", "outside", "evening", "where", "standing"
            ) {
                try reply(
                    """
                    "I was out \(delphine.isIn(backYard) ? "here" : "in the yard")." She lets that be the whole
                    answer for a moment. "Looking at the light on the wall, if you want it written down somewhere."
                    """)
            }
            // Her presence line was taught to stop watching the fire when she
            // leaves it; this row was written the same evening and was missed.
            // The wreckage is in the back garden and she is not, from 6:02 on.
            topic(
                "julian", "vane",
                when: { blastHappened },
                again: """
                    "He wrote to somebody last week and slept better after." A beat. "That was you, I take it."
                    """
            ) {
                let lookingAway =
                    delphine.isIn(backYard)
                    ? "She looks at the wreckage."
                    : "She stops looking at you."
                try reply(
                    """
                    "Don't." She says it quietly and without any heat in it. Then, after a while, in a voice she has
                    had to go and find: "He wrote to somebody last week and slept better after. That was
                    you." \(lookingAway) "You came out on the wrong Tuesday."
                    """)
            }
            topic(
                "julian", "vane",
                reply: """
                    "He wrote to somebody last week and slept better after." A beat. "That was you, I take it."
                    """)
        }

        // Her fallback, with one turn of state on it. The bare version reads
        // like a parse error the first time you get it; the point is that she
        // heard the question and decided against it. `topics` stays quiet when
        // nothing matches and it has no `fallback:`, so this rule — declared
        // after the table — is what answers.
        delphine.before(.ask, .tell) {
            guard command.topic != nil else { return }
            if $delphineHasDeflected.trips() {
                try reply(
                    """
                    She hears the question. She lets you watch her decide not to answer it, which is an answer of a
                    kind. Then she goes back to looking at whatever she was looking at.
                    """)
            }
            try reply("She goes on looking at whatever she was looking at.")
        }

        // Teague's alibi dies in three stages: the cook's testimony kills it,
        // the receipt breaks him, and what he told Constance is the keystone
        // the full ending turns on.
        talk.topics(
            of: teague, fallback: "\"Couldn't tell you, friend.\"",
            again: "\"We've been over that, friend.\" He finds something else on his sleeve."
        ) {
            // The lie, and it cannot be told before there is anything to tell
            // it about. He leaves at 5:44 and is off the map until ten past
            // six; asked at 5:34 in his own room he used to say he had left,
            // walked down, had a Coca-Cola and walked back — ten minutes before
            // he goes and twelve before there is anything to alibi.
            topic(
                "drugstore", "alibi", "evening", "colorado", "where",
                unless: .kettleSawTeague,
                when: { clock.now >= TimeOfDay(17, 46) },
                reply: """
                    "Drugstore on Colorado. Left here about half past, walked down, had a Coca-Cola, walked back.
                    Ask them, they know me."
                    """)
            topic(
                "drugstore", "alibi", "evening", "colorado", "where",
                unless: .kettleSawTeague,
                reply: """
                    "Tonight? Nothing to tell yet, friend. I want cigarettes and there's a drugstore on Colorado
                    that has them." He is pleased to be asked.
                    """)
            // He does not sit down anywhere until half past six. The gesture was
            // "He recrosses his legs", which is a chair he does not have for the
            // hour this row is most often asked in — rewritten rather than
            // branched, because a man can take his time over a sentence
            // standing up.
            topic(
                "drugstore", "alibi", "evening", "colorado", "where", "kitchen",
                knowing: .kettleSawTeague, unless: .teagueRecanted,
                reply: """
                    "Mrs. Kettle keeps a good kitchen and a better clock." He takes his time over it. "A man can
                    pass through a kitchen on his way to the drugstore. I'd check her figures."
                    """)
            topic(
                "drugstore", "alibi", "evening", "colorado", "where", "kitchen",
                knowing: .teagueRecanted,
                reply: "\"You've got the slip,\" he says. \"I'm done selling you the drugstore.\"")
            topic(
                "constance", "vane", "old lady", "mother", "told",
                knowing: .teagueRecanted, learning: .teagueLied,
                reply: """
                    "I told the old lady he'd gone out. That's all I told her. I wanted half an hour in that lab and
                    I didn't want her watching the yard while I had it." He looks past you. "It wasn't a lie
                    that was supposed to do anything."
                    """)
            topic(
                "constance", "vane", "old lady", "mother",
                unless: .teagueRecanted,
                reply: "\"The old lady? Keeps to her parlour.\" He finds something on his sleeve to straighten.")
            topic(
                "notebooks", "pages", "ledger",
                knowing: .notebooksSold,
                reply: """
                    "Call it salvage," he says, before you have put a name to it. "The lab wanted those pages once
                    and wants them now, and the mails in between were me."
                    """)
            topic(
                "notebooks", "pages",
                reply: "\"Vane's notebooks? Wouldn't know. I write my own pages.\"")
            topic(
                "julian", "vane",
                knowing: .teagueRecanted,
                reply:
                    "\"He was all right. Let me alone, let the rent ride.\" He looks at his hands. \"He was all right.\""
            )
        }

        // Pike's lie has a second floor — the earlier visit was not about
        // notebooks — and the ledger only opens the first one. The table's
        // `again:` cannot read `hatIsOff` — see there — so it is written to a
        // gesture he has in both halves of the evening. (#334)
        talk.topics(
            of: pike, fallback: "\"I don't see how that concerns me.\"",
            again: "\"I've given you that.\" Nothing in his face moves."
        ) {
            topic(
                "visit", "house", "before", "first",
                unless: .notebooksSold,
                reply:
                    "\"My first time at the house. I had the address only this week.\" He adjusts the hat he has not taken off."
            )
            topic(
                "visit", "house", "before", "first",
                knowing: .notebooksSold,
                reply: """
                    "I have been here before." He says it like a man initialling a correction. "Not for notebooks.
                    You were in that trade once. You can imagine the shape of the report I filed."
                    """)
            topic(
                "notebooks", "pages", "papers", "lab",
                reply: """
                    "The men we have now prefer the notebooks in order. I was sent to put them in order." He starts
                    a surname, gets as far as the first vowel, and files it back where he keeps it.
                    """)
            // The gesture is not deleted, it is moved: a man wearing the hat
            // tips it, and a man holding it turns it. Split on the same fact
            // the `visit` rows two above already split on.
            topic(
                "julian", "vane",
                unless: .notebooksSold,
                reply: """
                    "A capable man. Indiscreet." The hat brim comes down a degree. "Capable stopped being a defence
                    some years ago."
                    """)
            topic(
                "julian", "vane",
                knowing: .notebooksSold,
                reply: """
                    "A capable man. Indiscreet." He turns the hat once by its brim and stops. "Capable stopped being
                    a defence some years ago."
                    """)
        }

        // Mrs. Kettle is the mechanism by which the schedule becomes
        // testimony. Her answers are not authored prose: each one reads the
        // person's timetable, so a schedule edit changes what she says with
        // it. This is the demonstration the whole game exists to make — see
        // the mechanics contract in `docs/games/fulminate.md`.
        //
        // The lookup is the mechanic and is untouched. What each row gained is
        // the check that the clock has *reached* the minute it quotes: they
        // used to interpolate a hard-coded future `TimeOfDay` into
        // unconditional past tense, so at 5:38 she testified in the past tense
        // about a blast eight minutes off. The Teague row was worse than prose,
        // because it carries `learning:` and so taught a fact before the event
        // that teaches it. Constance's `julian` row is the precedent.
        //
        // A table-level `again:` is one `String`, evaluated where the rules are
        // declared and not in the turn that prints it, so it cannot branch on
        // the room the way a `perform:` row can. It has to be a sentence that
        // is true everywhere she goes instead — and she is out in the back
        // garden from 5:48 to six, where the pot is not.
        //
        // It retires `reply:` rows only, and every row below is now `perform:`
        // or carries its own, so nothing reaches it today — corrected rather
        // than left as it was, so the next `reply:` row here inherits a sentence
        // that travels.
        talk.topics(
            of: kettle, fallback: "\"That I couldn't say.\"",
            again: "\"I've said my piece on that one.\" And she has."
        ) {
            topic(
                "teague", "boarder", "howard",
                learning: .kettleSawTeague,
                when: { clock.now >= Fulminate.sawTeague }
            ) {
                // Two crossings, two lookups. She is at the stove from half past
                // until 5:48, so she watched both: the back stairs at 5:36 with
                // the hat already on, and the wordless return from the yard door
                // at 5:42. The row used to put the first event at the second
                // minute — the timetable read only ever supplied the room, and
                // both stops are the kitchen, so the lookup could not see it.
                // One read of `teagueDay`: it is a computed `var` that rebuilds
                // the whole stop list, and this row now asks it two questions.
                let day = teagueDay
                try reply(
                    """
                    "Mr. Teague come down my back stairs into the \(room(day, at: Fulminate.teagueCameDown)) at
                    twenty-four minutes to six with his hat already on, and he come back into the
                    \(room(day, at: Fulminate.sawTeague)) at eighteen minutes to and never said a word. I know
                    because the pot goes on at a quarter to, and I was standing right there getting it ready."
                    """)
            }
            // The present-tense halves. Each one declines the account rather
            // than giving it early, and the Teague row says when to come back:
            // the pot goes on at a quarter to six, which is the same fact her
            // testimony is anchored on.
            // Its own `again:`, because the table's — "I've said my piece on
            // that one" — would take back the invitation this row just made,
            // and the invitation is the whole of its job.
            topic(
                "teague", "boarder", "howard",
                again: "\"Once the pot's on,\" she says. \"I'll not guess for you before then.\"",
                reply: """
                    "Mr. Teague?" The pot gets a stir. "He's about. Ask me again once the pot's on and I'll have
                    something for you."
                    """)
            // Her account of the blast is not complete until Mrs. Vane has gone
            // back in at 5:54, which is the last minute it quotes.
            topic("constance", "mrs vane", "mother", "old lady", when: { clock.now >= TimeOfDay(17, 54) }) {
                try reply(
                    """
                    "Mrs. Vane was in the \(room(constanceDay, at: Fulminate.blast)) when it went, and stood out in
                    the \(room(constanceDay, at: Fulminate.afterBlast)) after with the rest of us. Then back in,
                    without a word said."
                    """)
            }
            topic("constance", "mrs vane", "mother", "old lady") {
                try reply(
                    """
                    "Mrs. Vane is in the \(room(constanceDay, at: clock.now)). You will get more out of me than you
                    will out of her, and you will not get much out of me."
                    """)
            }
            topic("delphine", "marsh", "miss", when: { clock.now >= Fulminate.blast }) {
                try reply(
                    """
                    "Miss Marsh was in the \(room(delphineDay, at: Fulminate.blast)) when it went. I'll say that for
                    her, and she can do with it what she likes."
                    """)
            }
            topic("delphine", "marsh", "miss") {
                try reply(
                    """
                    "Miss Marsh is in the \(room(delphineDay, at: clock.now)), and has been since she got here. She
                    does that."
                    """)
            }
            topic("pike", "doctor", "visitor", when: { clock.now >= Fulminate.afterBlast }) {
                try reply(
                    """
                    "The doctor sat in the \(room(pikeDay, at: Fulminate.blast)) with his hat on from the minute he
                    come. He was out in the \(room(pikeDay, at: Fulminate.afterBlast)) after, holding it."
                    """)
            }
            // She misses nothing, which includes the one thing that changes
            // about him all evening — and hers is the one of the five reachable
            // before the blast, since a player can take the ledger up, show it
            // and be back in this kitchen inside ten turns. The lookup is
            // untouched: it proves the room and nothing else in the sentence.
            // (#334)
            topic("pike", "doctor", "visitor") {
                let hat =
                    hatIsOff
                    ? "with his hat in his hand, which is new"
                    : "with his hat on, and he has not had it off since he come"
                try reply(
                    """
                    "The doctor is in the \(room(pikeDay, at: clock.now)) \(hat). Make of that what you like."
                    """)
            }
            // Julian keeps no timetable, so this one is hers alone. It carries
            // no time gate, and she is out on the grass from 5:48 to six, so
            // the stirring has to know where she is standing — the same repair
            // the table's `again:` above could not take.
            //
            // Its own `again:`, because a `perform:` row is not retired by the
            // table's, and this row had been leaning on the table's to stop
            // repeating. Frame-free for the same reason the table's is.
            topic(
                "julian", "vane", "son",
                again: "\"He had his supper and he went out. That is the whole of it.\""
            ) {
                let busyHands =
                    kettle.isIn(kitchen)
                    ? "The pot gets a stir it does not need."
                    : "She dries her hands again on the same apron."
                try reply(
                    """
                    "Mr. Julian had his supper at five and carried a plate of it out to the shed." \(busyHands) "I
                    have fed that boy since he was eleven."
                    """)
            }
        }

        // He stands at the wreckage from 5:52 on. He knows exactly one useful
        // thing and will not say it unless somebody asks him for it — the
        // deadline reaches the page here or not at all.
        talk.topics(
            of: patrolman, fallback: "\"Best keep back from there.\"",
            again: "\"Told you what I know about that.\""
        ) {
            topic(
                "coroner", "county", "deputy", "downtown", "deadline", "happens", "next", "now",
                reply: """
                    "County man's coming out from downtown. Deputy coroner." He looks at the wreckage rather than at
                    you. "Due by ten of seven, they said. He writes it up and that's what it is. If you've got
                    something for him, have it ready."
                    """)
            topic(
                "wreckage", "fire", "debris", "body", "vane", "julian",
                reply: """
                    "Not till the county man's been." He shifts his feet. "There's a body in there. I've seen where
                    it is. That's the last I'll say about it."
                    """)
            topic(
                "names", "notebook", "statement", "report",
                reply: """
                    "I take names. I don't take statements." He taps the notebook without opening it. "You want to
                    give something, give it to the county man, and don't be slow about it."
                    """)
        }

        // The four pieces of physical evidence, each of which flips a story.
        // These are the four paragraphs the case turns on, and they are
        // therefore the four a player is most likely to try twice; each carries
        // an `again:` so that trying twice gets an answer rather than a
        // recital. The mechanics contract's exception is Mrs. Kettle, who has
        // no row here.

        // He is in the front hall until half past six and his own room after,
        // and neither has a chair in it — the gesture is his hands now, which
        // he has wherever he is standing.
        talk.shows(
            receipt, to: teague, learning: .teagueRecanted,
            again: "\"You've got the slip,\" he says, and does not look at it a second time.",
            reply: """
                He looks at it for a while. "Six-oh-five," he says. "Yeah." He hands it back and does not let go of
                it straight away. "I went after. I needed to have been somewhere."
                """)

        // The line says she takes it, so she takes it. It used to assert a
        // transfer nothing performed, which is also what let the player hand
        // her the same glove all evening.
        talk.shows(
            glove, to: constance, learning: .constanceBroke,
            again: "The glove is in her lap. She has not looked down at it since she put it there."
        ) {
            glove.move(heldBy: constance)
            try reply(
                """
                She takes it out of your hand, which you were not expecting, and turns it over once. "I have been
                \(constance.isIn(parlour) ? "sitting" : "standing") here," she says, "trying to remember whether I
                put it back."
                """)
        }

        talk.shows(
            ledger, to: pike, learning: .notebooksSold,
            // This `again:` was the sharpest of the seven: it is only reachable
            // *after* the reply beside it has taken the hat off, so it
            // contradicted its own row on that row's very next firing. It needs
            // no gate — by the time it can print, the hat is always in his
            // hands. (#334)
            again:
                "\"You have shown me that,\" he says, turning the hat over in his hands. \"My answer has not improved.\"",
            reply: """
                He reads the last four pages without touching the book. "Dates and page numbers," he says, and takes
                his hat off at last. "I paid for those. I never asked whose hand did the copying."
                """)

        talk.shows(
            letters, to: delphine, learning: .delphineCleared,
            again: "\"I have read them,\" she says. \"Once was more than enough for both of us.\"",
            reply: """
                She unties the string and reads the top one through, all the way, before she hands it back. "Now
                you've read them," she says. "So you know what they are not."
                """)

        // `ACCUSE CONSTANCE` wins the game. The two endings differ by one
        // learned fact — the keystone — because a player who never finds out
        // why she believed the lab was empty has solved the case without
        // understanding it. Every other name falls through to the default
        // action, which is the losing one.
        constance.before(.accuse) {
            if !blastHappened {
                try reply("There is nothing to accuse anybody of. Not yet.")
            }
            say(
                talk.knows(.teagueLied)
                    ? """

                    The county man writes for a long time. When he is finished he reads it back, and there are two
                    names in it, and only one of them meant anything by it.
                    """
                    : """

                    The county man writes down her name and closes the book. He does not ask why, and you do not
                    have an answer that would fit in the space provided.
                    """)
            try end(won: true)
        }
    }

    var map: WorldMap {
        frontHall.west(parlour)
        parlour.east(frontHall)

        frontHall.south(kitchen)
        kitchen.north(frontHall)

        kitchen.west(backYard)
        backYard.east(kitchen)

        kitchen.down(cellar)
        cellar.up(kitchen)

        // The lab is open for the three turns between the blast and the radio
        // car, and the police own it after that. Only the way in closes; the
        // way out never does.
        backYard.north(
            carriageHouse,
            when: { !wreckageSealed },
            otherwise: Fulminate.gapRefusal)
        carriageHouse.south(backYard)

        frontHall.up(landing)
        landing.down(frontHall)

        landing.west(study)
        study.east(landing)

        landing.east(boardersRoom)
        boardersRoom.west(landing)

        // The street is not an option. A man wrote to you and is now dead in
        // his mother's back garden; leaving is the one thing you can't do.
        frontHall.east(blocked: Fulminate.streetRefusal)
        frontHall.out(blocked: Fulminate.streetRefusal)

        // The back stairs are the household's, not yours. Blocked rather than
        // absent, because the kitchen's description names them and the stock
        // "You can't go that way" reads like the game forgot.
        kitchen.up(blocked: Fulminate.backStairsRefusal)

        player.starts(in: frontHall)
        watch.startsWorn

        hallClock.starts(in: frontHall)
        telephone.starts(in: frontHall)
        coat.starts(in: frontHall)
        receipt.starts(inside: coat)
        hallFloor.starts(in: frontHall)
        hatStand.starts(in: frontHall)
        hallTable.starts(in: frontHall)
        frontDoor.starts(in: frontHall)
        frontStairs.starts(in: frontHall)
        fixtures.hallPassage.starts(in: frontHall)

        parlourFurniture.starts(in: parlour)
        grate.starts(in: parlour)
        parlourLamp.starts(in: parlour)
        wallpaper.starts(in: parlour)

        stove.starts(in: kitchen)
        drawer.starts(in: kitchen)
        flashlight.starts(inside: drawer)
        pineTable.starts(in: kitchen)
        backStairs.starts(in: kitchen)
        cellarSteps.starts(in: kitchen)
        cellarStepsBelow.starts(in: cellar)
        yardDoor.starts(in: kitchen)
        fixtures.pot.starts(in: kitchen)

        glove.starts(in: cellar)
        coalBin.starts(in: cellar)

        gardenWall.starts(in: backYard)
        dryGrass.starts(in: backYard)
        carriageHouseOutside.starts(in: backYard)
        fixtures.backStep.starts(in: backYard)
        labLamp.starts(in: backYard)
        // Hidden until 5:46. Before that there is nothing alight in this garden.
        yardFire.starts(in: backYard)

        toolRack.starts(in: carriageHouse)
        cot.starts(in: carriageHouse)
        stovePipe.starts(in: carriageHouse)
        labShell.starts(in: carriageHouse)
        labDoor.starts(in: carriageHouse)

        workbench.starts(in: carriageHouse)
        can.starts(in: carriageHouse)
        debris.starts(in: carriageHouse)
        blastDust.starts(in: carriageHouse)
        julian.starts(in: carriageHouse)

        // Off the map until the radio car brings him at 5:52.
        patrolman.starts(in: street)

        // Carried rather than placed, so the words travel with the men who
        // never put them down. Neither is listed in a room.
        fixtures.pikeHat.starts(heldBy: pike)
        fixtures.teagueJacket.starts(heldBy: teague)
        fixtures.kettleApron.starts(heldBy: kettle)
        fixtures.policeNotebook.starts(heldBy: patrolman)

        // Everyone starts where their own timetable says they are at 5:30, so
        // the opening tableau and the schedule can't disagree.
        teague.starts(in: teagueDay.location(at: clock.start))
        constance.starts(in: constanceDay.location(at: clock.start))
        kettle.starts(in: kettleDay.location(at: clock.start))
        delphine.starts(in: delphineDay.location(at: clock.start))
        pike.starts(in: pikeDay.location(at: clock.start))

        runner.starts(in: landing)

        desk.starts(in: study)
        ledger.starts(in: study)
        letters.starts(in: study)
        studyLamp.starts(in: study)

        typewriter.starts(in: boardersRoom)
        suitcase.starts(in: boardersRoom)
        sheet.starts(in: boardersRoom)
        bed.starts(in: boardersRoom)
        ceilingLight.starts(in: boardersRoom)
    }
}
