import Foundation
import GnustoActors
import GnustoConversation
import GnustoMeleeCombat
import GnustoScoring
import GnustoSpellcasting
import GnustoTestSupport
import Testing

@testable import CloakOfDarkness
@testable import Dungeon
@testable import Fulminate
@testable import Gnusto
@testable import Gramarye
@testable import Lighthouse

/// Regression tests for security, correctness, parser, plugin, playtest, and
/// demo-game defects uncovered and fixed during the full-codebase audit.
struct AuditRegressionTests {
    // MARK: - SaveFile & WorldState Hardening

    @Test("SaveFile.read rejects symlinks before opening the target")
    func saveFileReadRejectsSymlinks() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let (definition, state) = try Bootstrap.buildCore(OperaHouse())
        let realFile = dir.appendingPathComponent("real.gnusto")
        try SaveFile.write(state, title: definition.title, to: realFile)

        let link = dir.appendingPathComponent("link.gnusto")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: realFile)

        #expect(throws: SaveFile.ReadError.unreadable) {
            _ = try SaveFile.read(from: link, matching: definition, pristineState: state)
        }
    }

    @Test("SaveStore.existingSaves ignores symlinks")
    func saveStoreIgnoresSymlinks() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let realFile = dir.appendingPathComponent("slot1.gnusto")
        try Data("{}".utf8).write(to: realFile)
        let link = dir.appendingPathComponent("alias.gnusto")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: realFile)

        let slots = SaveStore.existingSaves(in: dir)
        #expect(slots.map(\.name) == ["slot1"])
        #expect(SaveStore.existingSave("alias", in: dir) == nil)
    }

    @Test(
        "WorldState.isConsistent rejects corrupted player placement, non-actor holder, duplicate them, and oversized lastCommand"
    )
    func worldStateConsistencyRejectsCorruptFields() throws {
        let (definition, pristine) = try Bootstrap.buildCore(OperaHouse())
        let cloakID = try #require(definition.items.keys.first { "\($0)" == "cloak" })
        let foyerID = try #require(definition.locations.keys.first { "\($0)" == "foyer" })

        var badPlayerPlacement = pristine
        badPlayerPlacement.place(.player, .room(foyerID))
        #expect(!badPlayerPlacement.isConsistent(with: definition))

        var badHolder = pristine
        badHolder.place(cloakID, .heldBy(cloakID))
        #expect(!badHolder.isConsistent(with: definition))

        var duplicateThem = pristine
        duplicateThem.pronounThem = [cloakID, cloakID]
        #expect(!duplicateThem.isConsistent(with: definition))

        var hugeLastCommand = pristine
        hugeLastCommand.lastCommand = [
            String(repeating: "a", count: StandardParser.inputByteLimit + 1)
        ]
        #expect(!hugeLastCommand.isConsistent(with: definition))
    }

    // MARK: - Parser & Engine Correctness

    @Test("StandardParser rejects oversized raw inputs cleanly before allocating huge token arrays")
    func parserRejectsOversizedInput() async throws {
        let huge = String(repeating: "look ", count: 2_000)
        let transcript = try await play(OperaHouse(), [huge])
        #expect(transcript.contains("I didn't understand that sentence."))
    }

    @Test("ambiguous `put <noun>` disambiguates instead of hijacking into `put <noun> down`")
    func ambiguousPutDoesNotHijackToPutDown() async throws {
        struct TwoBrassGame: Game {
            let title = "Two Brass"
            let intro = "A table."
            let hall = Location { name("Hall") }
            let key = Item { name("brass key") }
            let bell = Item { name("brass bell") }
            let box = Item {
                name("box")
                container
                openable
                startsOpen
            }
            var map: WorldMap {
                player.starts(in: hall)
                key.startsHeld
                bell.startsHeld
                box.starts(in: hall)
            }
        }

        let transcript = try await play(TwoBrassGame(), ["put brass"])
        #expect(transcript.contains("Which do you mean"))
        #expect(!transcript.contains("Dropped."))
    }

    @Test("ambiguous visible addressee prompts instead of silently picking one actor")
    func ambiguousAddresseePrompts() async throws {
        struct TwoGuardsGame: Game {
            let title = "Two Guards"
            let intro = "At the gate."
            let gate = Location { name("Gate") }
            let eastGuard = Actor { name("east guard") }
            let westGuard = Actor { name("west guard") }
            var map: WorldMap {
                player.starts(in: gate)
                eastGuard.starts(in: gate)
                westGuard.starts(in: gate)
            }
        }

        let transcript = try await play(TwoGuardsGame(), ["guard, hello"])
        #expect(transcript.contains("Which do you mean"))
    }

    @Test("lone commas do not report `,` as an unknown word or trigger false multi-object errors")
    func loneCommasAreHandledCleanly() async throws {
        struct CommaGame: Game {
            let title = "Comma"
            let intro = "A room."
            let room = Location { name("Room") }
            let coin = Item { name("coin") }
            let box = Item {
                name("box")
                container
                openable
                startsOpen
            }
            var map: WorldMap {
                player.starts(in: room)
                coin.starts(inside: box)
                box.starts(in: room)
            }
        }

        let world = try GameWorld(game: CommaGame())
        _ = await world.begin()
        let report1 = await world.performAudited("take , from box")
        #expect(!report1.result.prose.contains("I don't know the word \",\""))
        #expect(!report1.audit.unknownWords.contains(","))

        let report2 = await world.performAudited("put coin in , box")
        #expect(!report2.result.prose.contains("multiple objects"))
    }

    @Test(
        "opening an already-open locked item says it is already open, and open/close announce light changes"
    )
    func openAndCloseDarknessAndLockPrecedence() async throws {
        struct LanternBoxGame: Game {
            let title = "Lantern Box"
            let intro = "Dark cell."
            let cell = Location {
                name("Dark Cell")
                dark
                description("Stone walls gleam in the lamp light.")
            }
            let lantern = Item {
                name("lantern")
                lightSource
                startsLit
            }
            let chest = Item {
                name("chest")
                container
                openable
            }
            let ironKey = Item { name("iron key") }
            let oddDoor = Item {
                name("door")
                openable
                startsOpen
                scenery
            }
            var map: WorldMap {
                player.starts(in: cell)
                chest.startsHeld
                lantern.starts(inside: chest)
                ironKey.startsHeld
                oddDoor.starts(in: cell)
                oddDoor.lockedBy(ironKey)
            }
        }

        let transcript = try await play(LanternBoxGame(), ["open chest", "open door", "close chest"])
        expectInOrder(
            transcript,
            [
                "Stone walls gleam in the lamp light.",
                "already open",
                "pitch black",
            ])
    }

    @Test("inventory omits hidden direct held items")
    func inventorySkipsHiddenHeldItems() async throws {
        struct HiddenItemGame: Game {
            let title = "Hidden Item"
            let intro = "A hall."
            let hall = Location { name("Hall") }
            let token = Item {
                name("hidden token")
                hidden
            }
            var map: WorldMap {
                player.starts(in: hall)
                token.startsHeld
            }
        }

        let transcript = try await play(HiddenItemGame(), ["inventory"])
        #expect(!transcript.contains("hidden token"))
        #expect(transcript.contains("empty-handed"))
    }

    @Test("GameWorld.performAudited refuses to advance turns after game over")
    func performAuditedStopsAfterFinalStatus() async throws {
        struct InstantWinGame: Game {
            let title = "Instant"
            let intro = "Here."
            let room = Location { name("Room") }
            let button = Item { name("button") }
            var map: WorldMap {
                player.starts(in: room)
                button.starts(in: room)
            }
            var rules: Rules {
                button.before(.push) {
                    say("Click.")
                    try end(won: true)
                }
            }
        }

        let world = try GameWorld(game: InstantWinGame())
        _ = await world.begin()
        _ = await world.performAudited("push button")
        let movesAtEnd = await world.state.moves
        let after = await world.performAudited("wait")
        #expect(after.result.prose.isEmpty)
        #expect(await world.state.moves == movesAtEnd)
    }

    // MARK: - Playtest MCP & Route Hardening

    @Test("MCPServer.handle rejects non-object JSON values and batches with -32600")
    func mcpServerRejectsNonObjectAndBatchJSON() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }

        let server = MCPServer(
            name: "gnusto-playtest",
            version: "test",
            instructions: nil,
            tools: PlaytestTools.table(
                for: try PreparedGame(OperaHouse()),
                environment: ["GNUSTO_PLAYTEST_DIR": root.path]))

        let invalidFrames = [
            "[]",
            #"[{"jsonrpc":"2.0","id":1,"method":"initialize"}]"#,
            "123",
            "\"hi\"",
            "null",
        ]
        for invalid in invalidFrames {
            let raw = try #require(await server.handle(line: invalid))
            let json = try JSONValue(text: raw)
            #expect(json["error"]?["code"]?.intValue == -32600)
        }
    }

    @Test("PlaytestRoute.load rejects transcript commands inside route files")
    func playtestRouteRejectsScriptCommands() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }

        let env = ["GNUSTO_PLAYTEST_ROUTES": dir.path]
        let routesDir = PlaytestRoute.root(game: "OperaHouse", environment: env)
        try FileManager.default.createDirectory(at: routesDir, withIntermediateDirectories: true)
        try #"{"seed":0,"commands":["script /tmp/escape.txt"]}"#.write(
            to: routesDir.appendingPathComponent("bad.json"), atomically: true, encoding: .utf8)

        #expect(throws: PlaytestError.self) {
            _ = try PlaytestRoute.load(named: "bad", game: "OperaHouse", environment: env)
        }
    }

    @Test("PlaytestReplay expect does not match echoed player command lines")
    func playtestReplayExpectIgnoresCommandEcho() async throws {
        let prepared = try PreparedGame(OperaHouse())
        let outcome = try await PlaytestReplay.run(
            prepared: prepared,
            commands: ["examine xyzzyecho"],
            seed: 0,
            expect: "> examine xyzzyecho")
        let verdict = try #require(outcome.verdict)
        #expect(!verdict.found)
    }

    // MARK: - Plugins & TestSupport Regressions

    @Test("Conversation rolls back heard/fact when a topic handler throws refuse")
    func pluginActorAndConversationRegressions() async throws {
        struct TalkGame: Game {
            let title = "Talk"
            let intro = "Parlor."
            let parlor = Location { name("Parlor") }
            let witness = Actor { name("witness") }
            let talk = Conversation()
            @Global var blockReply = true

            var content: GameContents { talk }
            var map: WorldMap {
                player.starts(in: parlor)
                witness.starts(in: parlor)
            }
            var rules: Rules {
                talk.topics(of: witness) {
                    topic("secret", learning: Fact("learnedSecret"), again: "Already told.") {
                        if blockReply {
                            try refuse("Not yet.")
                        }
                        say("The secret is out.")
                    }
                }
            }
        }

        let world = try GameWorld(game: TalkGame())
        _ = await world.begin()

        let r1 = await world.perform("ask witness about secret")
        #expect(r1.prose.contains("Not yet."))

        let r2 = await world.perform("ask witness about secret")
        #expect(r2.prose.contains("Not yet."))
        #expect(!r2.prose.contains("Already told."))
    }

    @Test("Spellcasting deducts cost when effect exits with handled() and clamps mana at zero")
    func spellcastingCommitsCostOnHandled() async throws {
        struct CastGame: Game {
            let title = "Cast"
            let intro = "Tower."
            let tower = Location { name("Tower") }
            let magic = Spellcasting(memorySlots: 1, maxMana: 5)

            var content: GameContents { magic }
            var verbs: [SyntaxRule] { [.glow] }
            var actions: [IntentAction] {
                magic.spell(.glow, called: "glow", cost: .energy(4)) {
                    say("A bright flash!")
                    try handled()
                }
            }
            var map: WorldMap {
                player.starts(in: tower)
            }
        }

        let transcript = try await play(CastGame(), ["glow", "spells", "glow"])
        expectInOrder(
            transcript,
            [
                "A bright flash!",
                "1 of 5",
                "lack the magical energy",
            ])
    }

    @Test("stockFragment and expectNoStockRefusal handle .live lines without crashing")
    func stockFragmentHandlesLiveLines() {
        let liveLine: GameText.Line<GameText.Nothing> = .live {
            "Should never be called outside a turn."
        }
        #expect(stockFragment(of: liveLine).isEmpty)
        expectNoStockRefusal("Ordinary game prose.", [liveLine])
    }

    // MARK: - Demo Game Regressions

    @Test("Lighthouse accepts `light beacon with oil lamp` to win")
    func lighthouseLightBeaconWithLamp() async throws {
        let transcript = try await play(
            Lighthouse(),
            [
                "north",
                "take key",
                "unlock door with key",
                "open door",
                "east",
                "open chest",
                "take lamp",
                "take can",
                "light lamp",
                "west",
                "up",
                "light beacon with lamp",
            ],
            seed: 0)
        #expect(transcript.contains("comes up roaring"))
    }

    @Test("Gramarye requires being in study or gallery to cast unbar")
    func gramaryeUnbarRequiresStudyOrGallery() async throws {
        let transcript = try await play(
            Gramarye(),
            [
                "take spellbook",
                "cast glow",
                "take passwall scroll",
                "memorize unbar",
                "cast unbar",
                "west",
                "cast passwall",
                "north",
                "memorize unbar",
                "cast unbar",
            ],
            seed: 0)
        #expect(transcript.contains("There is no warded door here to unbar."))
    }
}

extension Gnusto.Intent {
    #if true
    #verb("glow", ["glow"])
    #endif
}
