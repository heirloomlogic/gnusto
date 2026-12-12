import Gnusto

/// The three questions this run drew, in the order they will be asked.
///
/// A wrapper struct rather than a bare `[Int]` so the `GlobalValue`
/// conformance is owned here instead of declared retroactively on a
/// standard-library type — ``RoyalPuzzleGrid``'s reason exactly.
struct QuizPaper: Codable, Sendable, GlobalValue {
    var questions: [Int] = []

    init(questions: [Int] = []) { self.questions = questions }

    init(from decoder: any Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        questions = (try? box.decode([Int].self, forKey: .questions)) ?? []
    }
}

// MARK: - The quiz

extension DungeonEndgame {
    /// How many of the eight the source has, how many are asked, and how many
    /// wrong answers to one of them end it for good.
    static let quizQuestionCount = 8
    static let quizQuestionsAsked = 3
    static let quizWrongAnswersAllowed = 5

    /// Each question against the words that answer it, indexed the way
    /// ``Prose/quizQuestion(_:)`` indexes them. A question with two acceptable
    /// spellings lists both.
    ///
    /// **Words, not intents.** This table is the only thing that knows the
    /// answers, and it is read after the turn is already spent — see
    /// ``Intent/answer``, which says what it used to be and why.
    static let quizAnswers: [[String]] = [
        ["temple"], ["forest"], ["30003"], ["flask"],
        ["rub"], ["skeleton"], ["knife", "rusty knife"], ["nowhere", "none"],
    ]

    /// Knocking at the wooden door, the questions behind it, and the eight
    /// answers.
    @RuleBuilder var quizRules: Rules {
        // The one door in the game that answers. Every other door gets the
        // game-wide `.knock` rule in ``Dungeon``, which names this one to stay
        // out of its way: `before` rules run outside-in, so a world rule speaks
        // first, and the exception belongs where both halves are visible rather
        // than in a guard here.
        woodenDoor.before(.knock) { try knockAtTheWoodenDoor() }

        // The door does not open to hands. It opens to three right answers —
        // and once it has opened it stays open, because `quizWon` and
        // `woodenDoor.isOpen` are two records of one fact and `close door`
        // would otherwise part them: `knock` would then answer "The door
        // already stands open" at a door that is shut.
        woodenDoor.before(.open, .push, .pull, .attack) {
            guard !quizWon else { return }
            try refuse(Prose.woodenDoorWillNotBeForced)
        }
        woodenDoor.before(.close) { try refuse(Prose.woodenDoorWillNotBeShut) }

        // One rule for all eight, because there is one verb for all eight (see
        // ``Intent/answer``). It stands *aside* when no examination is running
        // rather than answering itself, because `world.before` fires ahead of
        // every location rule and the Riddle Room's door is listening for its
        // own word one scope down.
        world.before(.answer) {
            guard player.location == dungeonEntrance,
                let topic = command.topic, currentQuestion >= 0
            else { return }
            try answerTheQuestion(with: topic)
        }
    }

    /// Starting the quiz, or being told it is over.
    ///
    /// - Throws: always.
    func knockAtTheWoodenDoor() throws -> Never {
        try require(!quizWon, else: Prose.quizAlreadyWon)
        try require(!quizIsLost, else: Prose.quizIsOver)
        guard quizAsked < 0 else {
            // The clock starts again when he repeats the question at your
            // knock, for the reason ``answerTheQuestion(with:)`` gives below:
            // otherwise the daemon puts it a second time in the same breath he
            // first put it in.
            quizWaitedATurn = false
            try reply(Prose.quizQuestion(currentQuestion))
        }

        // Three drawn from eight without replacement, which is what makes a
        // second attempt at the door a different examination.
        var drawn: [Int] = []
        while drawn.count < Self.quizQuestionsAsked {
            let pick = random(0...(Self.quizQuestionCount - 1))
            if !drawn.contains(pick) { drawn.append(pick) }
        }
        quizPaper = QuizPaper(questions: drawn)
        quizAsked = 0
        quizWrong = 0
        quizWaitedATurn = false
        startDaemon("endgame.quiz")
        say(Prose.quizBegins)
        try reply(Prose.quizQuestion(currentQuestion))
    }

    /// Whether five wrong answers have ended the examination for good. Not a
    /// flag of its own: a right answer is the only thing that puts `quizWrong`
    /// back, and after the fifth wrong one nothing can.
    var quizIsLost: Bool { quizWrong >= Self.quizWrongAnswersAllowed }

    /// Which of the eight is on the table, or `-1` when none is.
    var currentQuestion: Int {
        let paper = quizPaper.questions
        guard quizAsked >= 0, paper.indices.contains(quizAsked) else { return -1 }
        return paper[quizAsked]
    }

    /// One answer, right or wrong — and a word that answers nothing is wrong,
    /// which is the source's behaviour and was not this game's until
    /// ``Intent/answer`` stopped spelling the answers into its rows.
    ///
    /// - Parameter topic: the words the player typed after `answer`, matched
    ///   against ``quizAnswers`` here — after the turn is already spent, which
    ///   is the whole of the fix.
    /// - Throws: always.
    func answerTheQuestion(with topic: Topic) throws -> Never {
        let asked = currentQuestion
        guard Self.quizAnswers.firstIndex(where: { $0.contains(topic.text) }) == asked
        else {
            quizWrong += 1
            guard !quizIsLost else {
                quizAsked = -1
                stopDaemon("endgame.quiz")
                try reply(Prose.quizFailedForGood)
            }
            try reply(Prose.quizWrongAnswer)
        }

        quizWrong = 0
        quizAsked += 1
        guard quizAsked >= Self.quizQuestionsAsked else {
            // The clock starts again on the new question, or he would put it a
            // second time in the same breath he first put it in.
            quizWaitedATurn = false
            say(Prose.quizRightAnswer)
            try reply(Prose.quizQuestion(currentQuestion))
        }

        quizAsked = -1
        $quizWon.trips()
        stopDaemon("endgame.quiz")
        woodenDoor.isOpen = true
        try reply(Prose.quizWonAndTheDoorOpens)
    }
}

// MARK: - The prison

extension DungeonEndgame {
    /// The cell with the bronze door in it. Cell four, and the whole of the
    /// puzzle is that you have to be inside it when it leaves the slot.
    static let cellWithTheBronzeDoor = 4

    /// How many cells are on the carousel.
    static let cellCount = 8

    /// The sundial, the button, the slot, and the ride out of it.
    @RuleBuilder var prisonRules: Rules {
        southCorridor.describe { "\(Prose.southCorridor)\n\n\(throughTheSouthDoorway)" }
        northCorridor.describe { "\(Prose.northCorridor)\n\n\(throughTheNorthDoorway)" }
        prisonCell.describe {
            dockedCell == Self.cellWithTheBronzeDoor ? Prose.prisonCellBronze : Prose.prisonCell
        }

        southSlot.describe { throughTheSouthDoorway }
        northSlot.describe { throughTheNorthDoorway }
        sundial.describe { Prose.sundialReading(Self.numberWord(dialSetting)) }

        sundial.before(.setTo) { try setTheDial() }
        sundial.before(.turn, .push, .pull, .turnOn) { try turnTheDial() }
        parapetButton.before(.push, .turnOn) { try pressTheParapetButton() }

        // A slot with nothing in it is a hole in the floor, not a room.
        northCorridor.before(.go) {
            guard command.direction == .south || command.direction == .in else { return }
            try require(dockedCell != 0, else: Prose.cellSlotEmptyRefusal)
        }

        treasury.onEnter {
            say(Prose.treasuryDoorCloses)
        }
    }

    /// What a corridor's doorway onto the slot shows. **Three answers, not
    /// two**: the shaft with no cell in it at all, the blank back of one of
    /// the seven ordinary cells, and cell four's bronze door.
    ///
    /// One function and not one per corridor, because the two corridors differ
    /// in exactly one of the three arms — they look at the same cell from
    /// opposite ends, so cell four's door is in the near wall from the south
    /// and the far wall from the north. Two switches is the shape that let
    /// them drift apart: the north one carried two branches for three states
    /// and called the far wall bare with the bronze door set in it. (#332)
    ///
    /// - Parameter bronzeDoor: how cell four reads from this side.
    /// - Returns: the paragraph the doorway shows.
    func throughTheDoorway(bronzeDoor: String) -> String {
        switch dockedCell {
        case 0: Prose.cellSlotEmpty
        case Self.cellWithTheBronzeDoor: bronzeDoor
        default: Prose.cellSlotFilled
        }
    }

    /// Seen from the South Corridor, whose north wall the cell stands against.
    var throughTheSouthDoorway: String {
        throughTheDoorway(bronzeDoor: Prose.bronzeDoorInTheSlot)
    }

    /// And from the North Corridor, which looks down the same cell the other
    /// way, so cell four's door is in the far wall of it.
    var throughTheNorthDoorway: String {
        throughTheDoorway(bronzeDoor: Prose.bronzeDoorAcrossTheSlot)
    }

    /// The word for a dial setting, so the sundial reads in English.
    ///
    /// - Parameter number: a setting from one to eight.
    /// - Returns: the word for it.
    static func numberWord(_ number: Int) -> String {
        ["one", "two", "three", "four", "five", "six", "seven", "eight"][
            max(1, min(8, number)) - 1]
    }

    /// `set dial to four`, the source's own spelling, from the player's own
    /// hands or from an order.
    ///
    /// The number is an object, because this engine hands a rule the *item* a
    /// noun resolved to and never the word the player typed. `set dial to
    /// sword` reaches here too — the parser resolved a noun, just not one on
    /// the face — so an unusable one is refused rather than silently rounded.
    ///
    /// - Throws: always.
    func setTheDial() throws -> Never {
        try require(atTheParapet, else: Prose.masterIsNotAtTheParapet)
        guard let named = command.indirectObject,
            let setting = numerals.firstIndex(of: named).map({ $0 + 1 })
        else {
            try refuse(Prose.sundialNeedsANumber)
        }
        try settleDial(on: setting)
    }

    /// Advancing the dial one number, for `turn dial` and its spellings — which
    /// name no number, so there is only one thing they can mean.
    ///
    /// - Throws: always.
    func turnTheDial() throws -> Never {
        try require(atTheParapet, else: Prose.masterIsNotAtTheParapet)
        try settleDial(on: dialSetting % Self.cellCount + 1)
    }

    /// Where both ways of moving the dial end: the pointer comes to rest, and
    /// whose hand did it decides the sentence — the whole prison turns on the
    /// Dungeon Master doing it from a room the player is not standing in.
    ///
    /// - Parameter setting: the number the pointer lands on.
    /// - Throws: always.
    func settleDial(on setting: Int) throws -> Never {
        dialSetting = setting
        try reply(
            Prose.sundialSet(
                Self.numberWord(setting), byHand: command.actor != dungeonMaster))
    }

    /// The button that turns the carousel. Pressed with the player inside the
    /// docked cell, it takes the player with it — which is the solve.
    ///
    /// - Throws: always.
    func pressTheParapetButton() throws -> Never {
        try require(atTheParapet, else: Prose.masterIsNotAtTheParapet)
        let riding = player.location == prisonCell
        let departing = dockedCell
        dockedCell = dialSetting
        bronzeDoor.isOpen = false

        if dockedCell == Self.cellWithTheBronzeDoor {
            bronzeDoor.reveal()
            bronzeDoor.move(to: southCorridor)
        } else {
            bronzeDoor.vanish()
        }

        guard riding, dialSetting != departing else {
            try reply(player.location == parapet ? Prose.carouselTurns : Prose.carouselTurnsUnseen)
        }

        // The cell you are standing in leaves the slot with you in it. Which
        // cell it was decides everything.
        let landing =
            departing == Self.cellWithTheBronzeDoor ? winningCell : lostCell
        lockedCellDoor.move(to: landing)
        if landing == winningCell {
            bronzeDoor.reveal()
            bronzeDoor.move(to: winningCell)
            bronzeDoor.isOpen = false
        }
        say(Prose.cellRidesOut)
        try enterTheHallway(at: landing)
    }

    /// Whether whoever is working the parapet's instruments is standing on it.
    /// The Dungeon Master executes an order in his own room, so this asks about
    /// him when he is the one being told.
    var atTheParapet: Bool {
        command.actor == dungeonMaster
            ? dungeonMaster.isIn(parapet) : player.location == parapet
    }
}

// MARK: - The Dungeon Master

extension DungeonEndgame {
    /// The rooms he will walk into. He follows you everywhere in the prison and
    /// refuses to set foot in a cell, which is what makes the solve possible:
    /// you can be somewhere he will not go and still be heard.
    var masterRoams: [Location] {
        [narrowCorridor, southCorridor, northCorridor, eastCorridor, westCorridor, parapet]
    }

    /// Where he can be spoken to from: the prison, and only the prison.
    ///
    /// He stands in the Narrow Corridor from the first turn of the game, because
    /// the prison is built around him and he has to be somewhere. Two engine
    /// paths then reach an actor who is not in the player's room — `.follow` is
    /// the engine's one far-sighted intent, and `takesOrders` makes him nameable
    /// out of sight, the way you call after the robot through a doorway — and
    /// **neither of them asks how far away he is**. So `follow master` and
    /// `master, stay` were answered from West of House on turn one, about a man
    /// two hundred rooms and one whole game away.
    ///
    /// It is the prison rather than his own room, because being heard from a
    /// cell he will not walk into is the solve — so this list **widens** what
    /// the engine allows, and narrows it in the same breath.
    ///
    /// The engine's default no longer reaches the whole map: it reaches the
    /// people the player has met and whoever is next door, which is what stops
    /// `follow master` and `master, stay` being answered at West of House. That
    /// fix does not retire this list and was never going to, because once he
    /// *has* been met he is nameable from anywhere, and no engine could derive
    /// *these three cells*. The split is the one the fix was designed around:
    /// the engine says who is far enough away to be nobody, and the game says
    /// "and also from in here."
    ///
    /// The second half is a guard rather than a declaration because there is no
    /// declaration to make — ``Earshot`` is the shape of one and gates sound
    /// only, and `reach { }` cannot carry it because an addressed order never
    /// reaches stage 0. A missing API, not a law. (#332)
    var masterEarshot: Earshot {
        Earshot(masterRoams + [prisonCell, winningCell, lostCell])
    }

    /// And whether he is close enough to be spoken to. He never leaves
    /// ``masterRoams`` — `masterStep` returns nothing else, the follow daemon is
    /// given the same list, and nothing takes him off the board — so where *he*
    /// is standing is not a question worth asking twice.
    var masterCanBeAddressed: Bool { masterEarshot.contains(player.location) }

    /// What he does, and the two things he will not do.
    @RuleBuilder var masterRules: Rules {
        // One guard for every verb that reaches him, declared first: `runBefore`
        // runs matching rules in declaration order and a plain return falls
        // through, so this is the whole of the distance test and the rules below
        // are about what he does.
        //
        // **It cannot be a `reach { }` rule**, which is where a distance guard
        // would otherwise belong: `DefaultActions.requireReachRules` bails when
        // `command.actor != nil`, so an addressed order never reaches stage 0 —
        // and `.follow`, `.greet` and `.go` are `reach: .notNeeded` in `cores`
        // besides.
        //
        // `.attack`/`.smash`/`.cut` are in the list for the reason the others
        // are, and are the reason to write it once: his staff resolves in *his*
        // scope, so `dungeon master, cut staff` bound its object and reached the
        // `die` rule from West of House on turn one. (#332)
        dungeonMaster.before(
            .attack, .smash, .cut, .stay, .follow, .go, .greet, .give, .lookIn,
            .setTo, .turn, .push, .turnOn
        ) {
            try require(masterCanBeAddressed, else: Prose.masterIsNotHere)
        }

        // Only when he is the one struck: an item rule also runs for the tool
        // slot and for the one addressed. Inside his earshot he is the only
        // person but the player, so a person in the object slot is him.
        dungeonMaster.before(.attack, .smash, .cut) {
            guard let struck = command.directObject, struck.isActor, !struck.isPlayer
            else { return }
            try die(Prose.masterKillsYou)
        }

        dungeonMaster.before(.stay) {
            masterStaying = true
            try reply(Prose.masterStays)
        }
        dungeonMaster.before(.follow) {
            masterStaying = false
            try reply(Prose.masterFollows)
        }

        dungeonMaster.before(.go) {
            guard let heading = command.direction else { try refuse(Prose.masterNeedsADirection) }
            guard let destination = masterStep(heading) else {
                try refuse(Prose.masterWillNotGoThatWay)
            }
            masterStaying = true
            let watching = player.location
            let from = dungeonMaster.location
            dungeonMaster.move(to: destination)
            // Three frames, not two. #336 split off the arrival and left the
            // other branch claiming a walk the player watched — which from
            // inside a cell, the one room this order exists to be given from,
            // they did not. (#332)
            let departure =
                switch watching {
                case destination: Prose.masterArrives
                case from: Prose.masterWalksOff
                default: Prose.masterWalksOffHeard
                }
            try reply(departure)
        }

        dungeonMaster.before(.greet, .give, .lookIn) { try reply(Prose.masterSaysNothing) }
    }

    /// Where a step in `heading` would take him, or `nil` for the directions he
    /// declines — every one of which is into a cell.
    ///
    /// - Parameter heading: the direction he was told to walk.
    /// - Returns: the room, or `nil`.
    func masterStep(_ heading: Direction) -> Location? {
        let here = dungeonMaster.location
        let routes: [(Location, Direction, Location)] = [
            (narrowCorridor, .north, southCorridor),
            (southCorridor, .south, narrowCorridor),
            (southCorridor, .east, eastCorridor),
            (southCorridor, .west, westCorridor),
            (eastCorridor, .north, northCorridor),
            (eastCorridor, .south, southCorridor),
            (westCorridor, .north, northCorridor),
            (westCorridor, .south, southCorridor),
            (northCorridor, .east, eastCorridor),
            (northCorridor, .west, westCorridor),
            (northCorridor, .north, parapet),
            (parapet, .south, northCorridor),
        ]
        return routes.first { $0.0 == here && $0.1 == heading }?.2
    }
}
