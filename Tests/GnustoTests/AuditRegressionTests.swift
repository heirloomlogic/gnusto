import Foundation
import GnustoTestSupport
import Testing

@testable import CloakOfDarkness
@testable import Gnusto

/// Regression tests for security, correctness, parser, plugin, playtest, and
/// demo-game defects uncovered and fixed during the full-codebase audit.
struct AuditRegressionTests {
    // MARK: - Parser & Action Correctness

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
}

extension Gnusto.Intent {
    #if true
    #verb("glow", ["glow"])
    #endif
}
