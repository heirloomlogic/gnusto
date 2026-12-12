import Foundation

/// The on-disk save format: a format version, the game's identity, and the
/// whole `WorldState` as JSON.
///
/// A save is keyed by *name* throughout — timers by their declared name,
/// globals by the property they were declared as — and the title-only
/// fingerprint can't tell two builds of one game apart. So a restore re-binds
/// what the current definition still declares, drops what it doesn't, and
/// supplies the pristine placement, autostart schedule, and lit, open, locked
/// and worn state for declarations an older save predates (a room's light
/// only when the save carries ``declaredLocations``). An author who adds an
/// item, room or timer, or retires a fuse or `@Global`, must not thereby void
/// every save their players are holding.
/// The complementary rule is that a name the definition *does* declare, whose
/// stored value a rule could not read back, refuses the whole file
/// (`WorldState.isConsistent(with:)`) — dropping *that* would restore a world
/// the game then traps on.
struct SaveFile: Codable {
    /// The format this build writes.
    ///
    /// Bump it when the shape changes in a way an older *reader* could not cope
    /// with: a key removed or renamed, a value's encoding changed, or a new
    /// property with no sensible default. Adding a property that *has* a
    /// default is not one of those — `WorldState.init(from:)` reads its absence
    /// as "this save predates it" and supplies the default, which is the whole
    /// point of hand-writing that coder. Bumping for an additive field would
    /// mean nothing and cost the reader nothing, so don't.
    ///
    /// What the bump does **not** buy, and this is the part to know before
    /// reaching for it: nothing threads `format` into `WorldState.init(from:)`.
    /// There is no `decoder.userInfo` plumbing and no per-format branch, so a
    /// build at format 2 with ``minimumReadableFormat`` still at 1 decodes a
    /// format-1 save with the format-2 decoder — and a renamed key would find
    /// no match and silently take its default, which is the quiet version of
    /// the very bug this file exists to prevent. The number by itself is a
    /// label, not a migration.
    ///
    /// So a genuine shape change costs a decision rather than a constant. Raise
    /// ``minimumReadableFormat`` with it and the old saves are refused
    /// honestly, in words the player can act on, at the price of every save
    /// they are holding. Leave the floor where it is and the decoder has to
    /// earn it: the renamed key falls back to the old key by hand, the changed
    /// encoding is read both ways, and the fallbacks stay until the floor
    /// finally rises past them. Both are real options; picking neither and
    /// bumping the number is the one that looks like it worked.
    // Format 2 keys persisted conversation memory by entity ID. Format 1 used
    // display names, so reading it would silently lose what every renamed or
    // same-named actor had already said.
    // Format 3 also keys treasure credits by entity ID. Formats 1 and 2
    // retain name-derived scoring keys and would award those credits again.
    static let currentFormat = 3

    /// The oldest format this build still reads.
    ///
    /// Two constants rather than one equality test, because `format ==
    /// currentFormat` refuses every older save *by construction* — so the
    /// mechanism meant to signal "the shape moved" instead said "start again",
    /// and bumping the version to fix a compatibility bug would have voided
    /// every save on disk. Raise this only when a format genuinely can no
    /// longer be read, and expect it to cost players their saves when it moves.
    static let minimumReadableFormat = 3

    let format: Int
    let title: String
    let state: WorldState
    /// Timer names declared by the build that wrote this save. Absent on
    /// legacy files; those fall back to the names present in their schedules.
    let declaredTimerNames: [String]?
    /// Locations declared by the build that wrote this save. A room has no
    /// placement to go missing, so this is how `reconcile` tells a room the
    /// save predates from one it knew. Absent on legacy files; those keep the
    /// saved `litRooms` as they are.
    let declaredLocations: [EntityID]?

    init(
        format: Int, title: String, state: WorldState,
        declaredTimerNames: [String]? = nil, declaredLocations: [EntityID]? = nil
    ) {
        self.format = format
        self.title = title
        self.state = state
        self.declaredTimerNames = declaredTimerNames
        self.declaredLocations = declaredLocations
    }

    /// Maximum save file size `read(from:matching:pristineState:)` will load
    /// into memory. Legitimate game states are tens of kilobytes; bounding the
    /// read prevents a huge or special file (e.g. a FIFO or `/dev/zero`) from
    /// exhausting memory or hanging the process before header validation.
    static let maximumFileBytes = 16 * 1024 * 1024

    /// Single-pass validated decoder: checks the header (`title` then `format`)
    /// before touching `state`, so a wrong-game or newer-format save still
    /// reports the right error without parsing the JSON document twice.
    private struct CheckedSaveFile: Decodable {
        static let expectedTitleKey = CodingUserInfoKey(
            rawValue: "Gnusto.SaveFile.expectedTitle")

        let state: WorldState
        let declaredTimerNames: [String]?
        let declaredLocations: [EntityID]?

        private enum CodingKeys: String, CodingKey {
            case format
            case title
            case state
            case declaredTimerNames
            case declaredLocations
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let format = try container.decode(Int.self, forKey: .format)
            let title = try container.decode(String.self, forKey: .title)
            // Title before format, because the title is the more fundamental
            // answer and the two can both be wrong at once: a save for *another
            // game* in a format this build doesn't read is not "written by a
            // different version of this game", and told that, a player goes looking
            // for an old build of something they were never playing.
            if let key = Self.expectedTitleKey,
                let expectedTitle = decoder.userInfo[key] as? String,
                title != expectedTitle
            {
                throw SaveFile.ReadError.wrongGame
            }
            guard (SaveFile.minimumReadableFormat...SaveFile.currentFormat).contains(format) else {
                throw SaveFile.ReadError.unsupportedFormat
            }
            state = try container.decode(WorldState.self, forKey: .state)
            declaredTimerNames = try container.decodeIfPresent(
                [String].self, forKey: .declaredTimerNames)
            declaredLocations = try container.decodeIfPresent(
                [EntityID].self, forKey: .declaredLocations)
        }
    }

    /// Why a read was rejected — mapped to distinct player-facing lines.
    enum ReadError: Error {
        /// Missing file, unreadable data, or not a save at all.
        case unreadable
        /// A save whose format this build does not read — written by a newer
        /// version, or older than ``minimumReadableFormat``. Distinct from
        /// `unreadable` because the file is fine and the player can act on it,
        /// where a corrupt one leaves them nothing to do.
        case unsupportedFormat
        /// A real save file, but for a different game title.
        case wrongGame
        /// A well-formed save for this game, but referentially inconsistent
        /// with the current definition — an unknown ID, a mistyped global, or a
        /// containment cycle a crafted or corrupt file could carry into the
        /// engine. Treated exactly like `unreadable` at the prompt.
        case inconsistent
    }

    /// Writes the state to `url`, silently overwriting any existing file. A
    /// pure serializer: it assumes the containing directory exists (the caller
    /// provisions the saves directory — see `SaveStore`). The file is tightened
    /// to owner-only (0600) after the write, since a save can carry a game's
    /// entire progress and the atomic replace creates a fresh inode each time.
    static func write(
        _ state: WorldState, title: String, declaredTimerNames: [String]? = nil,
        declaredLocations: [EntityID]? = nil, to url: URL
    ) throws {
        let file = SaveFile(
            format: currentFormat, title: title, state: state,
            declaredTimerNames: declaredTimerNames, declaredLocations: declaredLocations)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(file).write(to: url, options: .atomic)
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Reads a save from `url`, validates it against `definition`, and settles
    /// additions against `pristineState`, returning a state ready to install.
    /// Beyond the format and title fingerprint, the saved state must be
    /// referentially consistent with the definition (see
    /// `WorldState.isConsistent(with:)`); anything else is rejected rather than
    /// handed to the engine.
    ///
    /// - Parameters:
    ///   - url: the save file to read.
    ///   - definition: what this build declares.
    ///   - pristineState: the post-bootstrap state for this build.
    /// - Returns: the validated and reconciled world state.
    /// - Throws: ``ReadError`` when the file cannot be read or does not match
    ///   the current format, game, or definition.
    static func read(
        from url: URL, matching definition: GameDefinition, pristineState: WorldState
    ) throws(ReadError) -> WorldState {
        // Reject non-regular files (FIFOs, devices, directories), symlinks, and
        // oversized files before reading any bytes into memory.
        guard
            let values = try? url.resourceValues(
                forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
            values.isRegularFile == true,
            values.isSymbolicLink != true,
            let fileSize = values.fileSize,
            fileSize >= 0,
            fileSize <= Self.maximumFileBytes,
            let data = try? Data(contentsOf: url),
            data.count <= Self.maximumFileBytes
        else { throw .unreadable }

        let decoder = JSONDecoder()
        if let key = CheckedSaveFile.expectedTitleKey {
            decoder.userInfo[key] = definition.title
        }
        let file: CheckedSaveFile
        do {
            file = try decoder.decode(CheckedSaveFile.self, from: data)
        } catch let error as ReadError {
            throw error
        } catch {
            throw .unreadable
        }
        guard file.state.isConsistent(with: definition) else { throw .inconsistent }
        let reconciled = reconcile(
            file.state, with: definition, pristineState: pristineState,
            declaredTimerNames: file.declaredTimerNames,
            declaredLocations: file.declaredLocations)
        guard reconciled.isConsistent(with: definition) else { throw .inconsistent }
        return reconciled
    }

    /// Settles a validated save against what this build actually declares, so
    /// what `read` hands back is ready to install.
    ///
    /// Everything that reconciles a decoded file with reality lives here rather
    /// than at the restore prompt, because each piece is a property of the
    /// *format* — a caller that reads a save and forgot to run one of them
    /// would install a world the engine believes is impossible.
    ///
    /// - Parameters:
    ///   - state: the decoded, validated state.
    ///   - definition: what this build declares.
    ///   - pristineState: the post-bootstrap state for this build.
    ///   - declaredTimerNames: the timer roster stored by the build that wrote
    ///     the save, or `nil` for a legacy file.
    ///   - declaredLocations: the location roster stored by the build that
    ///     wrote the save, or `nil` for a legacy file.
    /// - Returns: the state to install.
    private static func reconcile(
        _ state: WorldState, with definition: GameDefinition, pristineState: WorldState,
        declaredTimerNames: [String]?, declaredLocations: [EntityID]?
    ) -> WorldState {
        var state = state
        // Bootstrap gives every item a placement, even an explicit `.nowhere`,
        // so a missing key is the signal that the save predates this item.
        // Take that item's placement from Bootstrap rather than trying to
        // reconstruct map semantics here.
        var newItems: Set<EntityID> = []
        for (id, placement) in pristineState.placements where state.placements[id] == nil {
            newItems.insert(id)
            state.place(id, placement)
        }
        // A room has no placement, so only the saved roster can say which
        // rooms are new. A legacy file has none and keeps its own room light.
        let newRooms =
            declaredLocations.map { Set(definition.locations.keys).subtracting($0) } ?? []
        // The save's sets say nothing true of an entity it never knew, so
        // those entities take their membership from the pristine state. A new
        // worn item keeps its mark through `unwearUnheld()` below, because
        // Bootstrap places a `startsWorn` item in the player's hands.
        func adopt(_ set: WritableKeyPath<WorldState, Set<EntityID>>, for ids: Set<EntityID>) {
            state[keyPath: set].subtract(ids)
            state[keyPath: set].formUnion(pristineState[keyPath: set].intersection(ids))
        }
        adopt(\.litRooms, for: newRooms)
        adopt(\.litItems, for: newItems)
        adopt(\.openItems, for: newItems)
        adopt(\.lockedItems, for: newItems)
        adopt(\.wornItems, for: newItems)
        // Decoding writes every property at once, funnels included, so the
        // boarding and the worn marks, which `place` keeps in step with a
        // placement, are settled here rather than taken on trust from the
        // file: a boarding whose vehicle isn't in the player's room is dropped,
        // exactly as a live stranding would, and so is a worn mark on anything
        // the player is not holding.
        state.strandIfSeparated()
        state.unwearUnheld()
        // Remember the save's schedule before filtering. If a timer kept its
        // name but changed kind, its old entry is discarded and must not then
        // masquerade as a newly declared autostart.
        let savedTimerNames = Set(state.activeFuses.keys).union(state.activeDaemons)
        // Current saves carry the full roster, which distinguishes a stopped
        // autostart from a timer added later. Legacy saves have only their live
        // schedules, so absence remains the best available age signal.
        let timersKnownToSave = declaredTimerNames.map(Set.init) ?? savedTimerNames

        // Re-bind the saved schedule and the saved globals to what this build
        // declares, dropping stale names and schedules of the wrong kind — the
        // policy this type's doc comment gives, applied in the one place that
        // can guarantee it ran.
        // A global that *is* declared has already been checked by
        // `isConsistent`; what goes here is only the unknown, and the `@Global`
        // then reads its declared default.
        state.activeFuses = state.activeFuses.filter {
            guard let event = definition.timers[$0.key] else { return false }
            if case .fuse = event.kind { return true }
            return false
        }
        state.activeDaemons = state.activeDaemons.filter {
            guard let event = definition.timers[$0] else { return false }
            if case .daemon = event.kind { return true }
            return false
        }
        // Bootstrap has already resolved timer names, kinds, autostart flags,
        // and fuse counts into the pristine schedules. Copy from that source of
        // truth only when the save never knew the timer under either kind.
        for (name, count) in pristineState.activeFuses where !timersKnownToSave.contains(name) {
            state.activeFuses[name] = count
        }
        for name in pristineState.activeDaemons where !timersKnownToSave.contains(name) {
            state.activeDaemons.insert(name)
        }
        state.globals = state.globals.filter { definition.globals[$0.key] != nil }
        return state
    }
}
