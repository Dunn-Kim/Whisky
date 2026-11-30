// swiftlint:disable file_length
//
//  Wine.swift
//  Whisky
//
//  This file is part of Whisky.
//
//  Whisky is free software: you can redistribute it and/or modify it under the terms
//  of the GNU General Public License as published by the Free Software Foundation,
//  either version 3 of the License, or (at your option) any later version.
//
//  Whisky is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY;
//  without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
//  See the GNU General Public License for more details.
//
//  You should have received a copy of the GNU General Public License along with Whisky.
//  If not, see https://www.gnu.org/licenses/.
//

import Foundation
import os.log

private let logger = Logger(subsystem: Bundle.whiskyBundleIdentifier, category: "Wine")

// swiftlint:disable type_body_length

/// The core interface for interacting with Wine on macOS.
///
/// The `Wine` class provides static methods for executing Wine processes, running Windows programs,
/// and managing Wine-related operations within a ``Bottle``. It handles environment configuration,
/// process management, and output streaming.
///
/// ## Overview
///
/// Wine is a compatibility layer that allows Windows applications to run on macOS. This class
/// abstracts the complexity of Wine process management and provides a Swift-friendly API.
///
/// ## Running Programs
///
/// To run a Windows executable:
///
/// ```swift
/// @MainActor
/// func launchGame(at url: URL, in bottle: Bottle) async throws {
///     try await Wine.runProgram(at: url, bottle: bottle)
/// }
/// ```
///
/// ## Wine Commands
///
/// Execute arbitrary Wine commands:
///
/// ```swift
/// @MainActor
/// func getWineVersion() async throws -> String {
///     return try await Wine.wineVersion()
/// }
/// ```
///
/// ## Thread Safety
///
/// Most public methods require `@MainActor` context because they interact with ``Bottle``
/// which is main-actor isolated.
///
/// ## Topics
///
/// ### Running Programs
/// - ``runProgram(at:args:bottle:environment:)``
/// - ``runWine(_:bottle:environment:)``
/// - ``runBatchFile(url:bottle:)``
///
/// ### Wine Processes
/// - ``runWineProcess(name:args:bottle:environment:)``
/// - ``runWineserverProcess(name:args:bottle:environment:)``
///
/// ### Utilities
/// - ``wineVersion()``
/// - ``killBottle(bottle:)``
/// - ``stopBottle(bottle:timeout:)``
/// - ``generateRunCommand(for:wineBinary:)``
/// - ``generateTerminalEnvironmentCommand(bottle:)``
public class Wine {
    /// The URL to the `wine` binary executable.
    ///
    /// This is the main Wine binary used to execute Windows applications.
    /// The binary is located within the WhiskyWine installation directory.
    public static let wineBinary: URL = WhiskyWineInstaller.binFolder.appending(path: "wine")
    /// URL to the `wineserver` binary for Wine server management.
    private static let wineserverBinary: URL = WhiskyWineInstaller.binFolder.appending(path: "wineserver")

    /// Run a process on a executable file given by the `executableURL`
    private static func runProcess(
        name: String? = nil, args: [String], environment: [String: String], executableURL: URL, directory: URL? = nil,
        fileHandle: FileHandle?
    ) throws -> AsyncStream<ProcessOutput> {
        let process = makeProcess(
            args: args, environment: environment, executableURL: executableURL, directory: directory
        )
        return try process.runStream(
            name: name ?? args.joined(separator: " "), fileHandle: fileHandle
        )
    }

    /// A process for the executable at `executableURL`, configured but not started.
    static func makeProcess(
        args: [String], environment: [String: String], executableURL: URL, directory: URL? = nil
    ) -> Process {
        let process = Process()
        process.executableURL = executableURL
        process.arguments = args
        process.currentDirectoryURL = directory ?? executableURL.deletingLastPathComponent()
        process.environment = environment
        process.qualityOfService = .userInitiated
        return process
    }

    /// Run a `wine` process with the given arguments and environment variables returning a stream of output
    private static func runWineProcess(
        name: String? = nil, args: [String], environment: [String: String] = [:],
        fileHandle: FileHandle?
    ) throws -> AsyncStream<ProcessOutput> {
        try runProcess(
            name: name, args: args, environment: environment, executableURL: wineBinary,
            fileHandle: fileHandle
        )
    }

    /// Run a `wineserver` process with the given arguments and environment variables returning a stream of output
    private static func runWineserverProcess(
        name: String? = nil, args: [String], environment: [String: String] = [:],
        fileHandle: FileHandle?
    ) throws -> AsyncStream<ProcessOutput> {
        try runProcess(
            name: name, args: args, environment: environment, executableURL: wineserverBinary,
            fileHandle: fileHandle
        )
    }

    /// Runs a Wine process with the given arguments and returns a stream of output.
    ///
    /// This method executes the Wine binary with the specified arguments within the context
    /// of a bottle. The bottle's settings are used to configure the Wine environment.
    ///
    /// - Parameters:
    ///   - name: An optional descriptive name for the process, used in logging.
    ///   - args: The command-line arguments to pass to Wine.
    ///   - bottle: The ``Bottle`` context in which to run the process.
    ///   - environment: Additional environment variables to set for this process.
    /// - Returns: An `AsyncStream` of ``ProcessOutput`` containing stdout, stderr, and lifecycle events.
    /// - Throws: An error if the process cannot be started.
    @MainActor
    public static func runWineProcess(
        name: String? = nil, args: [String], bottle: Bottle, environment: [String: String] = [:]
    ) throws -> AsyncStream<ProcessOutput> {
        let fileHandle = try makeFileHandle()
        fileHandle.writeApplicationInfo()
        fileHandle.writeInfo(for: bottle)

        prepareBottleForWine(bottleURL: bottle.url)
        let wineEnvironment = constructWineEnvironment(for: bottle, environment: environment)

        return try runProcess(
            name: name, args: args, environment: wineEnvironment, executableURL: wineBinary,
            fileHandle: fileHandle
        )
    }

    /// Runs a Wine server process with the given arguments and returns a stream of output.
    ///
    /// The Wine server manages shared resources and state for all Wine processes in a bottle.
    /// This method is typically used for administrative operations like killing all processes.
    ///
    /// - Parameters:
    ///   - name: An optional descriptive name for the process, used in logging.
    ///   - args: The command-line arguments to pass to wineserver.
    ///   - bottle: The ``Bottle`` context in which to run the server process.
    ///   - environment: Additional environment variables to set for this process.
    /// - Returns: An `AsyncStream` of ``ProcessOutput`` containing stdout, stderr, and lifecycle events.
    /// - Throws: An error if the process cannot be started.
    @MainActor
    public static func runWineserverProcess(
        name: String? = nil, args: [String], bottle: Bottle, environment: [String: String] = [:]
    ) throws -> AsyncStream<ProcessOutput> {
        let fileHandle = try makeFileHandle()
        fileHandle.writeApplicationInfo()
        fileHandle.writeInfo(for: bottle)

        let wineserverEnvironment = constructWineEnvironment(for: bottle, environment: environment)

        return try runProcess(
            name: name, args: args, environment: wineserverEnvironment, executableURL: wineserverBinary,
            fileHandle: fileHandle
        )
    }

    /// Result of a Wine program run, providing the exit code and log file URL
    /// for post-run diagnostics.
    public struct ProgramRunResult: Sendable {
        /// The exit code from the `wine start` process.
        public let exitCode: Int32
        /// URL to the log file created for this run.
        public let logFileURL: URL
        /// The UUID of the run log entry created for this run.
        ///
        /// Use this to correlate the run result with the run log history
        /// entry, e.g., to open the correct log entry in the console UI.
        public let runLogEntryId: UUID
        /// Completed once the session's output has closed: the log is then
        /// complete, the run log entry is marked finished, and every late
        /// output event has reached `onOutput`.
        ///
        /// A run returns when the `wine start` launcher exits, seconds after
        /// launch. The program it started, and the bottle's services, keep
        /// writing to the run's log until the bottle's session ends.
        public let outputCompletion: ProcessOutputCompletion
    }

    /// What a program launch runs once its bottle has been prepared for it.
    ///
    /// Returned by `prepareProgramLaunch`, and turned into a shell command by
    /// ``generateRunCommand(for:wineBinary:)``.
    struct PreparedLaunch: Equatable, Sendable {
        /// The environment `wine` runs with.
        ///
        /// Holds no `WINEDLLOVERRIDES` unless the overrides are meant for a
        /// process this launch spawns: preparation moved the launch's own
        /// overrides into the prefix registry, where no child inherits them.
        let environment: [String: String]
        /// The arguments `wine` runs with: `start /unix` and the program,
        /// preceded by `start explorer /desktop=...` for a program given its own
        /// virtual desktop or kept out of the bottle's.
        let arguments: [String]
    }

    /// Runs a Windows executable within a Wine bottle.
    ///
    /// This is the primary method for launching Windows applications. It prepares the bottle
    /// with `prepareProgramLaunch` and then executes the program using `wine start /unix`.
    ///
    /// ## Example
    ///
    /// ```swift
    /// @MainActor
    /// func launchGame() async throws {
    ///     let gameURL = bottle.url
    ///         .appendingPathComponent("drive_c")
    ///         .appendingPathComponent("Games")
    ///         .appendingPathComponent("MyGame.exe")
    ///
    ///     try await Wine.runProgram(at: gameURL, bottle: bottle)
    /// }
    /// ```
    ///
    /// - Parameters:
    ///   - url: The URL to the Windows executable (.exe) file.
    ///   - args: Optional command-line arguments to pass to the program.
    ///   - bottle: The ``Bottle`` in which to run the program.
    ///   - environment: Additional environment variables for this execution.
    ///   - programOverrides: Optional per-program setting overrides. `nil` fields inherit from bottle.
    ///   - programSettings: The program's settings, which carry its diagnostic `WINEDEBUG` preset.
    ///   - gameProfileEnvironment: Environment variables from the game's GameDB profile.
    ///   - overridesApplyToDescendants: Whether the DLL overrides belong to a process this
    ///     one spawns rather than to `url` itself, as when `steam.exe` launches a game.
    ///   - descendantExecutables: The executable names of what this launch starts, when the
    ///     overrides apply to descendants.
    ///   - ownSettingsExecutables: Executables among what this launch starts that keep their
    ///     own settings instead of the descendants' overrides, when those apply to descendants.
    ///   - onOutput: Receives the launch's output events as they arrive, starting with
    ///     ``ProcessOutput/started`` once the `wine` process is running. ``ProcessOutput/terminated(_:)``
    ///     is not the last event: what the program and the bottle's processes write after the
    ///     launcher exits keeps arriving, after this method has returned, until the result's
    ///     `outputCompletion` completes.
    /// - Returns: The exit code and log file of the run.
    /// - Throws: An error if the program cannot be started or Wine encounters an error.
    @discardableResult
    @MainActor
    public static func runProgram(
        at url: URL, args: [String] = [], bottle: Bottle, environment: [String: String] = [:],
        programOverrides: ProgramOverrides? = nil, programSettings: ProgramSettings? = nil,
        gameProfileEnvironment: [String: String] = [:],
        overridesApplyToDescendants: Bool = false,
        descendantExecutables: [String] = [],
        ownSettingsExecutables: [URL] = [],
        onOutput: (@MainActor (ProcessOutput) -> Void)? = nil
    ) async throws -> ProgramRunResult {
        let request = ProgramLaunchRequest(
            args: args, environment: environment,
            programOverrides: programOverrides, programSettings: programSettings,
            gameProfileEnvironment: gameProfileEnvironment,
            overridesApplyToDescendants: overridesApplyToDescendants,
            descendantExecutables: descendantExecutables,
            ownSettingsExecutables: ownSettingsExecutables,
            gameExecutableURLs: [],
            steamAppID: nil
        )
        return try await runProgram(at: url, bottle: bottle, request: request, onOutput: onOutput)
    }

    /// Runs a program once `prepare` has prepared the bottle for it.
    ///
    /// The public entry point prepares from its parameters. ``Program`` passes
    /// its own preparation instead, the one whose result `WhiskyCmd run --command`
    /// prints, so a program's launches and its printed command apply the same
    /// settings.
    ///
    /// - Parameters:
    ///   - url: The URL to the Windows executable (.exe) file.
    ///   - bottle: The ``Bottle`` in which to run the program.
    ///   - programSettings: The program's settings, whose `WINEDEBUG` preset the run log records.
    ///   - onOutput: Receives the launch's output events as they arrive, including what
    ///     arrives after ``ProcessOutput/terminated(_:)``, until `outputCompletion` completes.
    ///   - prepare: Prepares the bottle for the launch and returns what the launch runs.
    /// - Returns: The exit code and log file of the run.
    /// - Throws: An error if the bottle cannot be prepared or the program cannot be started.
    @MainActor
    static func runProgram(
        at url: URL, bottle: Bottle, programSettings: ProgramSettings?,
        onOutput: (@MainActor (ProcessOutput) -> Void)?,
        prepare: @MainActor () async throws -> PreparedLaunch
    ) async throws -> ProgramRunResult {
        // A move, copy or export has the bottle's files in flight; a launch would write into them.
        guard !bottle.inFlight else {
            throw NSError(
                domain: "com.franke.Whisky",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: String(localized: "bottle.error.busy")]
            )
        }
        // Note: Launcher detection and fix application happen before this method
        // is called: in Program.launchWithUserMode for a program, and via
        // LauncherFixes.detectAndApply in the app's run-a-file paths
        // (FileOpenView, BottleActionBar).

        // Disable App Nap if requested, so macOS doesn't throttle Whisky while it
        // pumps the session's output: held until the output closes, not only
        // while the `wine start` launcher runs.
        let activity = LaunchActivity(bottle: bottle)
        var sessionHoldsActivity = false
        defer {
            if !sessionHoldsActivity {
                activity.end()
            }
        }

        let launch = try await prepare()

        // Opened after preparation, not before: the registry imports during
        // preparation open logs of their own, and this way the program's log
        // stays the newest in the folder, the one people are asked to attach.
        let (fileHandle, logFileURL) = try makeFileHandleWithURL()
        fileHandle.writeApplicationInfo()
        fileHandle.writeInfo(for: bottle)

        let programName = url.lastPathComponent
        let runLogEntryId = recordRunStart(
            programName: programName, logFileURL: logFileURL, launch: launch,
            programSettings: programSettings, bottle: bottle
        )

        // Presence only: it publishes the program's name and clears it once the
        // bottle's wineserver goes idle.
        DiscordIntegration.shared.programLaunching(url, bottle: bottle)

        let session = ProgramSession(onOutput: onOutput)
        var exitCode: Int32 = 0
        let process = makeProcess(args: launch.arguments, environment: launch.environment, executableURL: wineBinary)
        // Game launches run user-interactive: on Apple Silicon the QoS class
        // decides whether the scheduler offers performance or efficiency cores
        // first, and a frame-producing process belongs on the former. Utility
        // Wine invocations and wineserver stay at .userInitiated.
        process.qualityOfService = .userInteractive
        for await output in try startTrackedProgram(
            process, name: programName, bottle: bottle, fileHandle: fileHandle,
            outputCompletion: session.pipeCompletion, lateOutput: session.lateOutput
        ) {
            onOutput?(output)
            if case let .terminated(code) = output {
                exitCode = code
            }
        }
        launcherDidExit(process, exitCode: exitCode)

        sessionHoldsActivity = true
        let completion = session.finish { [exitCode] in
            recordRunEnd(
                id: runLogEntryId, programName: programName, exitCode: exitCode,
                hasWineDebug: launch.environment.keys.contains("WINEDEBUG"), bottle: bottle
            )
            activity.end()
        }
        return ProgramRunResult(
            exitCode: exitCode, logFileURL: logFileURL, runLogEntryId: runLogEntryId, outputCompletion: completion
        )
    }

    /// Prepares a bottle to launch a program, without launching it.
    ///
    /// This is everything `runProgram` does before it starts the process: it
    /// adds the Noto CJK aliases once Source Han Sans is installed, resolves
    /// the effective graphics backend, builds the environment, and writes the
    /// launch's DLL overrides into the prefix registry. What it writes stays in the prefix, so running
    /// the returned arguments with the returned environment later, from a
    /// terminal, starts the program with the DLLs, fonts and settings a launch
    /// from Whisky gives it. What only happens while `runProgram` runs is not
    /// part of it: the log file and run log entry, the App Nap assertion, and
    /// the Discord presence.
    ///
    /// - Parameters:
    ///   - url: The URL to the Windows executable (.exe) file.
    ///   - args: Command-line arguments to pass to the program.
    ///   - bottle: The ``Bottle`` in which the program will run.
    ///   - environment: Additional environment variables for this execution.
    ///   - programOverrides: Optional per-program setting overrides. `nil` fields inherit from bottle.
    ///   - programSettings: The program's settings, which carry its diagnostic `WINEDEBUG` preset.
    ///   - gameProfileEnvironment: Environment variables from the game's GameDB profile.
    ///   - overridesApplyToDescendants: Whether the DLL overrides belong to a process this one
    ///     spawns. For a launcher they go to `descendantExecutables` and the environment keeps
    ///     none; otherwise they stay in the environment, since the registry can only scope
    ///     overrides to an executable whose name is known.
    ///   - descendantExecutables: The executable names of what this launch starts, when the
    ///     overrides apply to descendants. The overrides go into their `AppDefaults` entries,
    ///     replacing whatever an earlier launch or version left there.
    ///   - ownSettingsExecutables: Executables among what this launch starts that keep their
    ///     own settings: each one the user has tuned gets an entry from its own overrides, as a
    ///     launch of it from the Programs tab writes, and the descendants' overrides skip it.
    ///   - steamAppID: The game a `steam.exe -applaunch` launch starts. Its plan goes into the
    ///     bottle's ``steamGameRulesURL(bottleURL:)``, which the client reads when it starts the game.
    ///   - overrideWriter: What writes the DLL overrides into the prefix registry. Tests pass a
    ///     recorder, so they can see what a launch writes without running Wine.
    ///   - importer: What imports the CJK font aliases the prefix is missing. Tests pass a
    ///     recorder here too.
    ///   - virtualDesktopQuery: Whether the bottle's registry turns its virtual desktop on.
    ///     Only asked for a program whose override turns the virtual desktop off. Tests pin it.
    /// - Returns: The environment and `wine` arguments the launch runs with.
    /// - Throws: An error if the DLL override import cannot be started. A failed font
    ///   alias import is only logged.
    @MainActor
    static func prepareProgramLaunch(
        at url: URL, args: [String] = [], bottle: Bottle, environment: [String: String] = [:],
        programOverrides: ProgramOverrides? = nil, programSettings: ProgramSettings? = nil,
        gameProfileEnvironment: [String: String] = [:],
        overridesApplyToDescendants: Bool = false,
        descendantExecutables: [String] = [],
        ownSettingsExecutables: [URL] = [],
        gameExecutableURLs: [URL] = [],
        steamAppID: Int? = nil,
        overrideWriter: DLLOverrideWriter = { try await syncDLLOverrides(bottle: $0, scopes: $1) },
        importer: RegistryImporter = { try await importRegistry(document: $0, bottle: $1) },
        virtualDesktopQuery: VirtualDesktopQuery = { try await isVirtualDesktopEnabled(bottle: $0) }
    ) async throws -> PreparedLaunch {
        // Before any Wine process, the font alias import's `reg.exe` included: the
        // profile has to resolve under whichever name this runtime uses, or the
        // app boots into an empty one.
        prepareBottleForWine(bottleURL: bottle.url)
        // A Unity game gets Microsoft's VC++ DLLs next to it, loaded for this launch only.
        let unityDLLs = VCRuntimeIsolation.placeForUnity(
            executable: url, store: VCRuntimeIsolation.store(prefix: bottle.url)
        )
        // Likewise for the Unity games a launcher starts, such as the game `steam.exe -applaunch`
        // runs: each gets its entry's `n,b`, since the launcher's own environment is not theirs.
        let unityGames = overridesApplyToDescendants
            ? VCRuntimeIsolation.placeForUnity(
                executables: gameExecutableURLs, store: VCRuntimeIsolation.store(prefix: bottle.url)
            ) : [:]

        // Font aliases first, before any setting is read: their import can take
        // a few seconds, and a setting changed during it would leave this launch
        // with one backend's environment and another's. It must finish
        // before the program starts, since a process reads the aliases once, and
        // like every Wine process it reconciles the user profile before starting.
        await syncCJKFontReplacements(bottle: bottle, importer: importer)

        // The effective backend for this launch: a program-level override wins
        // over the bottle setting, and `.recommended` resolves to its concrete
        // backend. `.recommended` resolves against what is being launched: a
        // launcher is steered to WineD3D. Not when the
        // overrides are a descendant's, as with `steam.exe -applaunch`:
        // steam.exe is only the vehicle there and the plan is the game's, so the
        // game resolves the way the bottle's games do. A Chromium front end from
        // the curated table (3DMark) is steered the same way, while the
        // benchmarks and games it starts keep the bottle's backend, and so is an
        // Electron or NW.js app found by its files (#372).
        let steering = overridesApplyToDescendants ? nil : BackendSteering.inspect(executable: url)
        let effectiveBackendChoice = programOverrides?.graphicsBackend ?? bottle.settings.graphicsBackend
        let effectiveBackend = effectiveBackend(for: url, choice: effectiveBackendChoice, steering: steering)

        // The bottle composes its environment from its own resolution, which does
        // not know what is being launched, so pin the decision here: a steered
        // program's environment, its frame cap among it, then follows WineD3D.
        var programOverrides = programOverrides
        if effectiveBackendChoice == .recommended, effectiveBackend != GraphicsBackendResolver.resolve() {
            var pinned = programOverrides ?? ProgramOverrides()
            pinned.graphicsBackend = effectiveBackend
            programOverrides = pinned
        }

        var wineEnvironment = launchEnvironment(
            for: url, bottle: bottle, backend: effectiveBackend, environment: environment,
            unityDLLs: unityDLLs,
            programOverrides: programOverrides, programSettings: programSettings, callerProfile: gameProfileEnvironment,
            descendantExecutables: overridesApplyToDescendants ? descendantExecutables : nil,
            ownSettingsExecutables: ownSettingsExecutables, steering: steering
        )

        try await applyDLLOverrides(
            for: url, bottle: bottle,
            wineEnvironment: &wineEnvironment,
            applyToDescendants: overridesApplyToDescendants,
            descendantExecutables: descendantExecutables,
            ownSettingsExecutables: ownSettingsExecutables,
            unityGames: unityGames,
            writer: overrideWriter
        )

        if let steamAppID {
            let executables = descendantExecutables + ownSettingsExecutables.map(\.lastPathComponent)
            writeSteamGameRules(
                steamGameRules(appID: steamAppID, environment: wineEnvironment, executables: executables),
                bottleURL: bottle.url
            )
        }

        let arguments = await launchArguments(
            for: url, args: args, programOverrides: programOverrides, bottle: bottle, query: virtualDesktopQuery
        )
        // The launch's own environment wins, so a program can still name another icon.
        let dockIcon = await dockIconEnvironment(icon: IconCache.shared.icon(for: url), for: url)
        return PreparedLaunch(
            environment: wineEnvironment.merging(dockIcon) { current, _ in current }, arguments: arguments
        )
    }

    /// The concrete backend a launch runs on: an explicit choice as is, and
    /// Recommended resolved for what is launched, which steers a launcher, a
    /// Chromium front end, or an Electron or NW.js app to WineD3D. A steered pick
    /// is logged with its evidence.
    ///
    /// - Parameters:
    ///   - url: The executable being launched.
    ///   - choice: The program's backend override, else the bottle's backend.
    ///   - steering: Why `url` needs WineD3D, when it does and its overrides are its own.
    static func effectiveBackend(
        for url: URL, choice: GraphicsBackend, steering: BackendSteering?
    ) -> GraphicsBackend {
        guard choice == .recommended else { return choice }
        if let steering {
            let executable = url.lastPathComponent
            let evidence = steering.evidence
            logger.info("Recommended -> WineD3D for \(executable, privacy: .public) (\(evidence, privacy: .public))")
        }
        return GraphicsBackendResolver.resolution(for: steering).backend
    }

    /// The environment a launch runs with: `constructWineEnvironment` with the
    /// game's stored GameDB profile, plus the executable DXMT's Metal capture
    /// needs named.
    ///
    /// - Parameters:
    ///   - url: The executable being launched.
    ///   - bottle: The bottle it runs in.
    ///   - backend: The launch's effective graphics backend.
    ///   - environment: The program's own environment variables.
    ///   - programOverrides: The program's setting overrides.
    ///   - programSettings: The program's settings.
    ///   - callerProfile: The caller's GameDB profile environment (a Steam launch
    ///     plan's), which wins over a profile stored in the bottle settings.
    ///   - descendantExecutables: The game's executables when the launch only
    ///     carries their plan, or `nil` when `url` is what renders.
    ///   - ownSettingsExecutables: Executables this launch starts that keep their own settings.
    ///   - steering: Why `url` runs on WineD3D, when it does and its overrides are its own.
    @MainActor
    static func launchEnvironment(
        for url: URL, bottle: Bottle, backend: GraphicsBackend,
        environment: [String: String] = [:],
        unityDLLs: [String] = [],
        programOverrides: ProgramOverrides? = nil, programSettings: ProgramSettings? = nil,
        callerProfile: [String: String] = [:],
        descendantExecutables: [String]? = nil,
        ownSettingsExecutables: [URL] = [],
        steering: BackendSteering? = nil
    ) -> [String: String] {
        // The executables the runtime is told a backend for: Chromium-drawn ones on
        // WineD3D, then those with a backend of their own. The program's overrides
        // belong to its descendants when it only carries their plan.
        let launched = url.lastPathComponent
        var steered = LauncherType.detect(from: url)?.helperExecutables ?? []
        switch steering {
        case .launcher, .chromiumRuntime: steered.append(launched)
        case .chromiumFrontEnd, nil: break
        }
        let ownBackends = ownSettingsExecutables.compactMap { own in
            Program.persistedOverrides(for: own, bottleURL: bottle.url)?.graphicsBackend
                .map { (executable: own.lastPathComponent, backend: $0) }
        }
        let planBackend = programOverrides?.graphicsBackend
        let programBackends = (descendantExecutables ?? [launched]).compactMap { name in
            planBackend.map { (executable: name, backend: $0) }
        } + ownBackends

        // A game configuration applied before the game was in the bottle keeps
        // its variables in the bottle settings, scoped to the game's executables.
        // The caller's profile (a Steam launch plan) wins where both set one.
        let gameProfileEnvironment = bottle.settings.gameConfigProfile(launching: url, caller: callerProfile)

        // Program overrides flow through the programUser layer.
        var wineEnvironment = constructWineEnvironment(
            for: bottle, environment: environment, programOverrides: programOverrides,
            programSettings: programSettings, gameProfileEnvironment: gameProfileEnvironment,
            steeredExecutables: steered, programBackends: programBackends, unityDLLs: unityDLLs
        )
        nameDXMTCaptureExecutable(
            in: &wineEnvironment, backend: backend, metalTrace: bottle.settings.metalTrace,
            url: url, descendantExecutables: descendantExecutables
        )
        // However the client starts, it reads the rules of the games it starts from here.
        if launched.lowercased() == "steam.exe", wineEnvironment["WINE_COMPATDB_FILE"] == nil {
            wineEnvironment["WINE_COMPATDB_FILE"] = steamGameRulesURL(bottleURL: bottle.url).path(percentEncoded: false)
        }
        return wineEnvironment
    }

    /// The `AppDefaults` entries for the executables a launch leaves on their
    /// own settings: each one with persisted overrides gets the set a launch
    /// of it from the Programs tab composes from them. One without any is left
    /// out, so the launch keeps off whatever entry it already has.
    ///
    /// - Parameters:
    ///   - executables: The executables that keep their own settings.
    ///   - bottle: The bottle they run in.
    /// - Returns: Each tuned executable's name and DLL overrides, in the order given.
    @MainActor
    static func ownSettingsDLLOverrides(
        for executables: [URL], bottle: Bottle
    ) -> [(executable: String, overrides: String)] {
        executables.compactMap { url in
            guard let own = Program.persistedOverrides(for: url, bottleURL: bottle.url) else { return nil }
            let environment = constructWineEnvironment(for: bottle, programOverrides: own)
            return (url.lastPathComponent, environment["WINEDLLOVERRIDES"] ?? "")
        }
    }

    /// Names the executable for DXMT's Metal capture, which DXMT ignores the
    /// capture switch without.
    ///
    /// Only when the launch runs on DXMT with Metal trace on, and never over a
    /// value the user set in the program's environment.
    static func nameDXMTCaptureExecutable(
        in environment: inout [String: String], backend: GraphicsBackend, metalTrace: Bool,
        url: URL, descendantExecutables: [String]?
    ) {
        guard backend == .dxmt, metalTrace, environment["DXMT_CAPTURE_EXECUTABLE"] == nil,
              let executable = dxmtCaptureExecutable(for: url, descendantExecutables: descendantExecutables)
        else { return }
        environment["DXMT_CAPTURE_EXECUTABLE"] = executable
    }

    /// The name DXMT's `DXMT_CAPTURE_EXECUTABLE` has to hold for a launch's
    /// Metal capture to happen: the executable that renders, without `.exe`.
    ///
    /// DXMT captures only when the variable equals the name of the executable
    /// it is loaded into. On `steam.exe -applaunch` that is the game, not the
    /// launcher. The game's executables come from a scan of its install folder
    /// in no particular order, with a crash handler or uninstaller among them,
    /// so one is named only when it is the only candidate left once those are
    /// set aside; otherwise naming the wrong one would capture nothing, and
    /// nothing is named.
    ///
    /// A running client starts the game with its own environment, so on
    /// `-applaunch` the name reaches the game through the bottle's
    /// ``steamGameRulesURL(bottleURL:)``, as long as the client was started
    /// by a Whisky that names that file.
    ///
    /// - Parameters:
    ///   - url: The executable being launched.
    ///   - descendantExecutables: The game's executables when the launch only
    ///     carries their plan, or `nil` when `url` is what renders.
    /// - Returns: The name to set, or `nil` when no single executable is known.
    static func dxmtCaptureExecutable(for url: URL, descendantExecutables: [String]?) -> String? {
        let name: String?
        if let descendantExecutables {
            var seen = Set<String>()
            let candidates = descendantExecutables.filter {
                !$0.isEmpty && !isAuxiliaryExecutable($0) && seen.insert($0.lowercased()).inserted
            }
            name = candidates.count == 1 ? candidates.first : nil
        } else {
            name = url.lastPathComponent
        }
        guard let name, !name.isEmpty else { return nil }
        return name.lowercased().hasSuffix(".exe") ? String(name.dropLast(4)) : name
    }

    /// Whether an executable in a game's folder is one that never renders the
    /// game: a crash handler or reporter, an uninstaller, a redistributable or
    /// prerequisite setup, or a launcher.
    static func isAuxiliaryExecutable(_ name: String) -> Bool {
        let lowercased = name.lowercased()
        let markers = ["crashhandler", "crashreport", "redist", "prereq", "setup", "launcher", "cefsubprocess"]
        return lowercased.hasPrefix("unins") || markers.contains { lowercased.contains($0) }
    }

    /// The `wine` arguments for a launch, honoring a program's virtual desktop override.
    ///
    /// `explorer /desktop=<name>` starts the program on the named desktop. A
    /// program set to On gets its own virtual desktop at its resolution. `root`
    /// is Wine's name for a desktop with no virtual desktop (Wine 9 and later),
    /// so a program set to Off runs outside the bottle's virtual desktop, even
    /// while the bottle is running; its child processes inherit that desktop.
    /// Off only takes the `root` route when the bottle's virtual desktop is on,
    /// so on a bottle without one the program launches exactly as it would with
    /// no override, on the same desktop as the bottle's other programs. Whether
    /// it is on comes from the registry, which is what Wine reads; the bottle's
    /// setting only mirrors it, and is only refreshed when its Display section
    /// is shown, so it is the fallback when the registry cannot be read.
    ///
    /// The explorer command is itself run through `start`: explorer stays up
    /// until the last program on its desktop quits, and `start` returns once it
    /// has started explorer, the way it returns once it has started a program.
    /// Run directly, the launch would last the whole session. `start /unix`
    /// stays inside the explorer command: explorer would otherwise start the
    /// program in Wine's working directory rather than the program's own folder.
    @MainActor
    private static func launchArguments(
        for url: URL, args: [String], programOverrides: ProgramOverrides?, bottle: Bottle,
        query virtualDesktopQuery: VirtualDesktopQuery
    ) async -> [String] {
        let start = ["start", "/unix", url.path(percentEncoded: false)] + args
        guard let overrides = programOverrides, let enabled = overrides.virtualDesktopEnabled else {
            return start
        }
        if enabled {
            let resolution = Self.resolveVirtualDesktopResolution(from: overrides)
            let desktopName = url.lastPathComponent.replacingOccurrences(of: " ", with: "_")
            return ["start", "explorer", "/desktop=\(desktopName),\(resolution)"] + start
        }
        let bottleHasVirtualDesktop = await (try? virtualDesktopQuery(bottle))
            ?? bottle.settings.virtualDesktopEnabled
        return bottleHasVirtualDesktop ? ["start", "explorer", "/desktop=root"] + start : start
    }

    /// Whether a bottle's virtual desktop is on: ``isVirtualDesktopEnabled(bottle:)``
    /// outside of tests.
    typealias VirtualDesktopQuery = @MainActor (_ bottle: Bottle) async throws -> Bool

    /// Resolves the virtual desktop resolution string from per-program overrides.
    ///
    /// Match Display reads the display the same way the bottle's Display
    /// section does (``ResolutionPreset/resolutionString(customWidth:customHeight:displaySize:)``).
    ///
    /// - Parameters:
    ///   - overrides: The program overrides containing display settings.
    ///   - displaySize: Reads the display size for Match Display. Defaults to the main display.
    /// - Returns: A resolution string like `"1920x1080"`.
    static func resolveVirtualDesktopResolution(
        from overrides: ProgramOverrides,
        displaySize: () -> (width: Int, height: Int)? = MainDisplay.pixelSize
    ) -> String {
        let fallback = ResolutionPreset.fallbackResolution
        return (overrides.resolutionPreset ?? .r1920x1080).resolutionString(
            customWidth: overrides.customResolutionWidth ?? fallback.width,
            customHeight: overrides.customResolutionHeight ?? fallback.height,
            displaySize: displaySize
        )
    }

    /// Generates the shell command for a launch that has already been prepared.
    ///
    /// This prints the launch's environment and arguments exactly as they are,
    /// without building the environment from the bottle again, so the command runs
    /// the way the launch would have: without the `WINEDLLOVERRIDES` that preparation moved
    /// into the prefix registry. Leaving the variable out is not enough for that,
    /// since the command only adds to the environment of the shell it runs in, and
    /// that shell may export the bottle's overrides already (`WhiskyCmd shellenv`
    /// and Open in Terminal do). So unless the launch sets the variable itself,
    /// `wine` runs through `env -u WINEDLLOVERRIDES`.
    ///
    /// - Parameters:
    ///   - launch: A launch from `prepareProgramLaunch`.
    ///   - wineBinary: The `wine` the command runs. Tests substitute a stub.
    /// - Returns: A shell-safe command string ready for execution.
    static func generateRunCommand(for launch: PreparedLaunch, wineBinary: URL = Wine.wineBinary) -> String {
        var words = [wineBinary.path(percentEncoded: false)] + launch.arguments
        if launch.environment["WINEDLLOVERRIDES"] == nil {
            words = ["env", "-u", "WINEDLLOVERRIDES"] + words
        }
        return shellCommand(ShellQuoting.commandLine(words), environment: launch.environment)
    }

    /// Prefixes `command` with an assignment for each environment variable.
    private static func shellCommand(_ command: String, environment: [String: String]) -> String {
        var wineCmd = command
        for envVar in environment {
            if isValidEnvKey(envVar.key) {
                // Keys are validated to be safe shell identifiers. Values are quoted,
                // which keeps the newlines between `WINE_COMPATDB` rules.
                wineCmd = "\(ShellQuoting.assignment(envVar.key, envVar.value)) " + wineCmd
            } else {
                logger.debug("Skipping invalid environment key '\(envVar.key)' in generateRunCommand")
            }
        }

        return wineCmd
    }

    /// Generates shell commands to configure a terminal session for Wine development.
    ///
    /// The generated commands set up the PATH, create convenient aliases for Wine tools,
    /// and export all necessary environment variables for the given bottle. This is the
    /// text `WhiskyCmd shellenv` prints and Open in Terminal evaluates.
    ///
    /// ## Usage
    ///
    /// Evaluate the output in zsh, bash or fish to enable Wine commands:
    ///
    /// ```bash
    /// eval "$(WhiskyCmd shellenv MyBottle)"
    /// # Afterwards you can use:
    /// wine myprogram.exe
    /// winecfg
    /// regedit
    /// ```
    ///
    /// - Parameter bottle: The ``Bottle`` to configure the environment for.
    /// - Returns: A multi-line string of shell export commands and aliases.
    @MainActor
    public static func generateTerminalEnvironmentCommand(bottle: Bottle) -> String {
        prepareBottleForWine(bottleURL: bottle.url)
        return generateTerminalEnvironmentCommand(
            binFolder: WhiskyWineInstaller.binFolder,
            environment: constructWineEnvironment(for: bottle)
        )
    }

    /// Renders the terminal environment for a Wine bin folder and a resolved environment.
    ///
    /// Every value, and the bin folder path, is quoted through ``ShellQuoting``, so nothing
    /// in it expands and `eval` sets each variable to exactly the string given here,
    /// control characters included. Apart from the constant `WINE` and alias lines,
    /// only the existing `$PATH` is left in double quotes, because it has to expand.
    /// Variables are emitted in key order so the output is stable from run to run.
    ///
    /// Split out of ``generateTerminalEnvironmentCommand(bottle:)`` so tests can point the
    /// bin folder at a path the installer never uses.
    static func generateTerminalEnvironmentCommand(binFolder: URL, environment: [String: String]) -> String {
        var cmd = """
        export PATH=\(ShellQuoting.quoted(binFolder.path)):\"$PATH\"
        export WINE=\"wine\"
        alias winecfg=\"wine winecfg\"
        alias msiexec=\"wine msiexec\"
        alias regedit=\"wine regedit\"
        alias regsvr32=\"wine regsvr32\"
        alias wineboot=\"wine wineboot\"
        alias wineconsole=\"wine wineconsole\"
        alias winedbg=\"wine winedbg\"
        alias winefile=\"wine winefile\"
        alias winepath=\"wine winepath\"
        """

        for (key, value) in environment.sorted(by: { $0.key < $1.key }) {
            if isValidEnvKey(key) {
                // Keys are validated to be safe shell identifiers. Values are single-quoted,
                // so `d3d11=n,b;dxgi=n,b` reaches the shell unchanged.
                cmd += "\nexport \(ShellQuoting.assignment(key, value))"
            } else {
                logger.debug("Skipping invalid environment key '\(key)' in generateTerminalEnvironmentCommand")
            }
        }

        return cmd
    }

    /// Run a `wineserver` command with the given arguments and return the output result
    @MainActor
    private static func runWineserver(_ args: [String], bottle: Bottle) async throws -> String {
        var result: [ProcessOutput] = []

        for await output in try Self.runWineserverProcess(args: args, bottle: bottle, environment: [:]) {
            result.append(output)
        }

        return result.compactMap { output -> String? in
            switch output {
            case .started, .terminated:
                nil
            case let .message(message), let .error(message):
                message
            }
        }.joined()
    }

    /// Runs a Wine command and returns the collected output as a string.
    ///
    /// This method executes Wine with the given arguments and waits for completion,
    /// collecting all output into a single string. Use this for commands where you
    /// need the complete result, such as queries or configuration commands.
    ///
    /// - Parameters:
    ///   - args: The command-line arguments to pass to Wine.
    ///   - bottle: Optional ``Bottle`` context. If `nil`, runs without a bottle prefix.
    ///   - environment: Additional environment variables.
    /// - Returns: The combined stdout and stderr output from the Wine process.
    /// - Throws: An error if the process cannot be started.
    ///
    /// - Note: This overload maintains backward compatibility with optional Bottle parameter.
    @discardableResult
    @MainActor
    public static func runWine(
        _ args: [String], bottle: Bottle?, environment: [String: String] = [:]
    ) async throws -> String {
        if let bottle {
            try await runWineWithBottle(args, bottle: bottle, environment: environment)
        } else {
            try await runWineWithoutBottle(args, environment: environment)
        }
    }

    /// Run a `wine` command with the given arguments and a bottle context
    ///
    /// - Parameters:
    ///   - createsLogFile: `false` for polls whose output is parsed rather
    ///     than read, such as `tasklist.exe`: a log file per poll buries the launch
    ///     logs people are asked to attach.
    ///   - isHelper: Whether the run is recorded in ``WineHelperActivity``, so the
    ///     wineserver it brings up does not read as orphaned.
    @discardableResult
    @MainActor
    static func runWineWithBottle(
        _ args: [String], bottle: Bottle, environment: [String: String] = [:], createsLogFile: Bool = true,
        isHelper: Bool = true
    ) async throws -> String {
        let bottleURL = bottle.url
        if isHelper {
            WineHelperActivity.shared.begin(bottleURL: bottleURL)
        }
        defer {
            if isHelper {
                WineHelperActivity.shared.end(bottleURL: bottleURL)
            }
        }
        var result: [String] = []
        let fileHandle = try createsLogFile ? makeFileHandle() : nil
        fileHandle?.writeApplicationInfo()
        fileHandle?.writeInfo(for: bottle)
        prepareBottleForWine(bottleURL: bottle.url)
        let wineEnvironment = constructWineEnvironment(for: bottle, environment: environment)

        for await output in try runWineProcess(args: args, environment: wineEnvironment, fileHandle: fileHandle) {
            switch output {
            case .started, .terminated:
                break
            case let .message(message), let .error(message):
                result.append(message)
            }
        }

        return result.joined()
    }

    /// Run a `wine` command without a bottle context (e.g., for --version queries)
    @discardableResult
    @MainActor
    private static func runWineWithoutBottle(
        _ args: [String], environment: [String: String] = [:]
    ) async throws -> String {
        var result: [String] = []
        let fileHandle = try makeFileHandle()
        fileHandle.writeApplicationInfo()

        for await output in try runWineProcess(args: args, environment: environment, fileHandle: fileHandle) {
            switch output {
            case .started, .terminated:
                break
            case let .message(message), let .error(message):
                result.append(message)
            }
        }

        return result.joined()
    }

    /// Returns the version string of the installed Wine binary.
    ///
    /// This queries Wine for its version and parses the result into a clean version string.
    /// Handles various Wine version formats including CrossOver Wine (WineCX).
    ///
    /// ## Example
    ///
    /// ```swift
    /// @MainActor
    /// func displayVersion() async throws {
    ///     let version = try await Wine.wineVersion()
    ///     print("Wine version: \(version)")  // e.g., "9.0"
    /// }
    /// ```
    ///
    /// - Returns: The Wine version string (e.g., "9.0", "8.0.2").
    /// - Throws: An error if Wine cannot be executed.
    @MainActor
    public static func wineVersion() async throws -> String {
        var output = try await runWineWithoutBottle(["--version"])
        output.replace("wine-", with: "")

        // Deal with WineCX version names
        if let index = output.firstIndex(where: { $0.isWhitespace }) {
            return String(output.prefix(upTo: index))
        }
        return output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whether `url` is a Windows batch script (`.bat` or `.cmd`, any case),
    /// which runs through ``runBatchFile(url:bottle:)`` rather than as a program.
    public static func isBatchFile(_ url: URL) -> Bool {
        ["bat", "cmd"].contains(url.pathExtension.lowercased())
    }

    /// Executes a Windows batch file (.bat or .cmd) within a bottle.
    ///
    /// This runs the batch file using `cmd /c` through Wine, allowing execution
    /// of Windows batch scripts for installation or configuration tasks.
    ///
    /// - Parameters:
    ///   - url: The URL to the batch file.
    ///   - bottle: The ``Bottle`` in which to run the script.
    /// - Returns: The output from the batch file execution.
    /// - Throws: An error if execution fails.
    @discardableResult
    @MainActor
    public static func runBatchFile(url: URL, bottle: Bottle) async throws -> String {
        // A script can start a launcher too, so it gets the aliases a program launch gets.
        await syncCJKFontReplacements(bottle: bottle)
        await syncAudioRegistry(bottle: bottle)
        // Whatever it starts runs under the bottle's wineserver, which is then Whisky's doing.
        noteUserLaunch(in: bottle)
        return try await runWine(["cmd", "/c", url.path(percentEncoded: false)], bottle: bottle)
    }

    /// Terminates all Wine processes running in a bottle.
    ///
    /// This sends a kill signal to the bottle's Wine server, which terminates all
    /// associated processes. The operation is fire-and-forget: errors are logged
    /// but not propagated to the caller.
    ///
    /// Use this to forcefully stop all programs in a bottle, for example when
    /// a game becomes unresponsive.
    ///
    /// - Parameter bottle: The ``Bottle`` whose processes should be terminated.
    /// - Note: This is intentionally non-blocking. Errors are logged but not propagated.
    @MainActor
    public static func killBottle(bottle: Bottle) {
        Task {
            do {
                _ = try await runWineserver(["-k"], bottle: bottle)
            } catch {
                Logger.wineKit.error("Failed to kill bottle '\(bottle.settings.name)': \(error.localizedDescription)")
            }
            // `-k` reaches only processes a running wineserver knows. Ones a dead
            // server left behind are stopped here, or they outlive every Stop.
            let prefix = bottle.url
            await Task.detached(priority: .userInitiated) { StrandedWineProcesses.stop(inPrefix: prefix) }.value
            // Posted whether or not the kill worked: views showing the bottle as
            // running or orphaned re-check by probing the wineserver.
            ProcessRegistry.shared.postChange(for: bottle.url)
        }
    }

    /// Starts `wineserver -k` for a bottle, or `nil` when it cannot be started.
    @MainActor
    private static func startWineserverKill(bottle: Bottle) -> Process? {
        let process = Process()
        process.executableURL = wineserverBinary
        process.arguments = ["-k"]
        process.currentDirectoryURL = wineserverBinary.deletingLastPathComponent()
        process.environment = constructWineEnvironment(for: bottle, environment: [:])
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            Logger.wineKit.error("Failed to kill bottle '\(bottle.settings.name)': \(error.localizedDescription)")
            return nil
        }
        return process
    }

    /// Kills a bottle's wineserver and blocks until the kill command returns.
    ///
    /// For `applicationWillTerminate` only: a `Task` queued there never runs
    /// because the process exits as soon as the delegate returns, so the
    /// asynchronous ``killBottle(bottle:)`` left every Wine process alive
    /// on quit whatever the kill-on-quit setting said. Anywhere else use
    /// ``stopBottle(bottle:timeout:)``, which does not block the main actor.
    ///
    /// - Returns: Whether `wineserver -k` finished before `timeout`.
    @MainActor
    @discardableResult
    public static func killBottleAndWait(bottle: Bottle, timeout: TimeInterval = 5) -> Bool {
        // Also when wineserver can't be started: the sweep doesn't need it.
        defer { StrandedWineProcesses.stop(inPrefix: bottle.url) }
        guard let process = startWineserverKill(bottle: bottle) else { return false }
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        return !process.isRunning
    }

    /// Kills a bottle's wineserver and waits, without blocking the main actor, until the
    /// kill command returns.
    ///
    /// - Returns: Whether `wineserver -k` finished before `timeout`. A caller that
    ///   moves or removes the prefix, or rewrites its registry files, next has to stop
    ///   on `false`: a server still alive keeps writing, and saves its own registry
    ///   over a merge when it exits.
    @MainActor
    public static func stopBottle(bottle: Bottle, timeout: TimeInterval = 5) async -> Bool {
        guard let process = startWineserverKill(bottle: bottle) else {
            ProcessRegistry.shared.postChange(for: bottle.url)
            return false
        }
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
        if !process.isRunning {
            let prefix = bottle.url
            await Task.detached(priority: .userInitiated) { StrandedWineProcesses.stop(inPrefix: prefix) }.value
        }
        ProcessRegistry.shared.postChange(for: bottle.url)
        return !process.isRunning
    }
}

// MARK: - Environment Key Validation

extension Wine {
    /// Reinitializes a Wine prefix to repair missing user directories.
    ///
    /// This method runs `wineboot --init` to reinitialize the Wine prefix,
    /// which creates any missing user profile directories that may have been
    /// deleted or never properly created during initial bottle setup.
    ///
    /// Use this method when winetricks or other dependency installations fail
    /// due to missing `%AppData%` or user profile directories.
    ///
    /// - Parameter bottle: The ``Bottle`` whose prefix should be repaired.
    /// - Throws: An error if wineboot fails to initialize the prefix.
    ///
    /// - Note: This operation may take several seconds as Wine reinitializes
    ///   the prefix and creates missing directories.
    @discardableResult
    @MainActor
    public static func repairPrefix(bottle: Bottle) async throws -> String {
        logger.info("Repairing Wine prefix for bottle '\(bottle.settings.name)'")
        return try await runWine(["wineboot", "--init"], bottle: bottle)
    }

    /// Checks if an environment variable key is a valid POSIX shell identifier.
    ///
    /// Valid names must start with an ASCII letter or underscore, followed by
    /// any combination of ASCII letters, digits, or underscores.
    /// This prevents shell injection through malicious environment variable keys.
    ///
    /// - Note: Uses explicit ASCII checks rather than Swift's Unicode-aware
    ///   `isLetter`/`isNumber` methods, since POSIX shells only accept ASCII
    ///   identifiers (`[A-Za-z_][A-Za-z0-9_]*`).
    ///
    /// - Parameter key: The environment variable name to validate.
    /// - Returns: `true` if the key is safe to use in shell commands.
    static func isValidEnvKey(_ key: String) -> Bool {
        guard let first = key.first else { return false }
        guard isAsciiLetter(first) || first == "_" else { return false }
        return key.allSatisfy { isAsciiLetter($0) || isAsciiDigit($0) || $0 == "_" }
    }

    /// Checks if a character is an ASCII letter (A-Z, a-z).
    static func isAsciiLetter(_ char: Character) -> Bool {
        guard let ascii = char.asciiValue else { return false }
        return (ascii >= 65 && ascii <= 90) || (ascii >= 97 && ascii <= 122) // A-Z or a-z
    }

    /// Checks if a character is an ASCII digit (0-9).
    static func isAsciiDigit(_ char: Character) -> Bool {
        guard let ascii = char.asciiValue else { return false }
        return ascii >= 48 && ascii <= 57 // 0-9
    }
}

/// Errors that can occur during Wine interface operations.
enum WineInterfaceError: Error {
    /// The response from Wine was invalid or could not be parsed.
    case invalidResponse
}

// MARK: - Logging Support

public extension Wine {
    /// Maximum size of a single Whisky log file written by Wine process logging.
    ///
    /// Policy: cap each individual log at 20 MiB.
    static let maxLogFileBytes: Int64 = 20 * 1_024 * 1_024

    /// Maximum total size allowed for all Whisky log files in `logsFolder`.
    ///
    /// Policy: cap total disk usage of Whisky's log directory at 200 MiB.
    static let maxLogsFolderBytes: Int64 = 200 * 1_024 * 1_024

    /// How much of the start of a log, the launch header and the early output
    /// after it, survives when the log reaches ``maxLogFileBytes``.
    static let logHeadBytes = 256 * 1_024

    /// How much of the newest output a log keeps after its truncation marker
    /// when it reaches ``maxLogFileBytes``. More than crash classification reads
    /// of a log's tail.
    static let logTailBytes = 1_024 * 1_024

    /// Marker written between a log's head and its newest output once the log
    /// has reached its cap.
    ///
    /// The line after it counts the log's truncations, so a reader following the log can
    /// tell one from the next (``WineLogFollower``).
    ///
    /// - Important: A truncated log holds this marker exactly once: each truncation cuts the
    ///   file back to its head, which ends before the marker. It counts toward `maxLogFileBytes`.
    static let logTruncationMarker =
        "\n[Whisky] Log truncated: output between the start of the log and the lines below "
            + "was dropped to keep the log under 20 MiB.\n"

    /// The URL to the directory where Wine process logs are stored.
    ///
    /// Logs are stored in `~/Library/Logs/{bundle-identifier}/` with ISO 8601
    /// timestamps as filenames.
    static let logsFolder = FileManager.default.urls(
        for: .libraryDirectory, in: .userDomainMask
    )[0].appending(path: "Logs").appending(path: Bundle.whiskyBundleIdentifier)

    /// Enforces log retention policy by deleting the oldest `.log` files until total size is under the limit.
    ///
    /// - Important: This method only operates on the provided folder and only deletes regular files with a `.log`
    ///   extension. It is intentionally best-effort: errors are logged but do not throw.
    static func enforceLogRetention(in folder: URL, maxTotalBytes: Int64) {
        do {
            let keys: [URLResourceKey] = [
                .isRegularFileKey,
                .contentModificationDateKey,
                .creationDateKey,
                .fileSizeKey
            ]
            let urls = try FileManager.default.contentsOfDirectory(
                at: folder,
                includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles]
            )

            struct LogFile {
                let url: URL
                let size: Int64
                let date: Date
            }

            var files: [LogFile] = []
            files.reserveCapacity(urls.count)

            for url in urls {
                guard url.pathExtension.lowercased() == "log" else { continue }
                let values = try url.resourceValues(forKeys: Set(keys))
                guard values.isRegularFile == true else { continue }
                let size = Int64(values.fileSize ?? 0)
                let date = values.contentModificationDate ?? values.creationDate ?? .distantPast
                files.append(LogFile(url: url, size: size, date: date))
            }

            var total: Int64 = files.reduce(0) { $0 + $1.size }
            guard total > maxTotalBytes else { return }

            // Oldest first
            files.sort { $0.date < $1.date }

            for file in files {
                guard total > maxTotalBytes else { break }
                do {
                    try FileManager.default.removeItem(at: file.url)
                    total -= file.size
                } catch {
                    let logPath = file.url.path(percentEncoded: false)
                    let errorDescription = error.localizedDescription
                    Logger.wineKit.error(
                        "Failed to remove log \(logPath, privacy: .public): \(errorDescription, privacy: .public)"
                    )
                }
            }
        } catch {
            let folderPath = folder.path(percentEncoded: false)
            let errorDescription = error.localizedDescription
            Logger.wineKit.error(
                "Failed to enforce retention in \(folderPath, privacy: .public): \(errorDescription, privacy: .public)"
            )
        }
    }

    /// Creates a new file handle for logging Wine process output.
    ///
    /// Each call creates a new log file with the current timestamp.
    /// The log directory is created if it doesn't exist.
    ///
    /// - Returns: A `FileHandle` open for writing to the new log file.
    /// - Throws: An error if the log directory or file cannot be created.
    static func makeFileHandle() throws -> FileHandle {
        let (handle, _) = try makeFileHandleWithURL()
        return handle
    }

    /// Creates a new file handle for logging and returns both the handle and the log file URL.
    ///
    /// This variant is used when the caller needs to track the log file location
    /// (e.g., for post-run crash classification).
    ///
    /// - Returns: A tuple of the open `FileHandle` and its log file `URL`.
    /// - Throws: An error if the log directory or file cannot be created.
    static func makeFileHandleWithURL() throws -> (FileHandle, URL) {
        try makeLogFile(in: logsFolderOverride ?? logsFolder, date: .now)
    }

    /// The folder ``makeFileHandleWithURL()`` creates logs in, instead of ``logsFolder``,
    /// for as long as a task binds it. Tests bind a temporary folder of their own, so the
    /// helper runs they make never write under `~/Library/Logs`, and test processes
    /// running in parallel never share a logs folder.
    @TaskLocal internal static var logsFolderOverride: URL?

    /// Creates a new log file in `folder`, named for `date`, and opens it for writing.
    ///
    /// The name is the ISO 8601 timestamp to the millisecond, with `-2`, `-3` and so on
    /// appended while that name is taken, and the file is only ever created, never
    /// replaced. Names used to stop at the second and the file was written atomically,
    /// so a helper started in the same second as a launch, such as the DLL override
    /// import, replaced the launch's log: the program went on writing to a file that
    /// was no longer on disk, and the log recorded for the run held only the helper's
    /// output.
    ///
    /// - Parameters:
    ///   - folder: The directory to create the log in. It is created if missing.
    ///   - date: The time the log is named for.
    /// - Returns: A tuple of the open `FileHandle` and its log file `URL`.
    /// - Throws: An error if the log directory or file cannot be created.
    internal static func makeLogFile(in folder: URL, date: Date) throws -> (FileHandle, URL) {
        if !FileManager.default.fileExists(atPath: folder.path) {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }

        // Enforce retention before creating a new log file.
        // This is best-effort and only impacts Whisky's own log directory.
        enforceLogRetention(in: folder, maxTotalBytes: maxLogsFolderBytes)

        let timestamp = date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        for attempt in 1 ... maxLogNameAttempts {
            let name = attempt == 1 ? timestamp : "\(timestamp)-\(attempt)"
            let fileURL = folder.appending(path: name).appendingPathExtension("log")
            if let handle = try createNewFile(at: fileURL) {
                return (handle, fileURL)
            }
        }
        throw POSIXError(.EEXIST)
    }

    /// How many names ``makeLogFile(in:date:)`` tries for one timestamp.
    private static let maxLogNameAttempts = 100

    /// Creates a file at `url` and opens it for writing, or returns `nil` when
    /// something already exists there. `O_EXCL` makes the check and the creation
    /// one step, so two writers can never end up sharing a path.
    private static func createNewFile(at url: URL) throws -> FileHandle? {
        let (descriptor, error) = url.withUnsafeFileSystemRepresentation { path -> (Int32, Int32) in
            guard let path else {
                return (-1, EINVAL)
            }
            let descriptor = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o644)
            return (descriptor, descriptor < 0 ? errno : 0)
        }
        if descriptor >= 0 {
            return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        }
        guard error == EEXIST else {
            throw POSIXError(POSIXErrorCode(rawValue: error) ?? .EIO)
        }
        return nil
    }

    /// Classifies the output from a Wine process run for crash patterns.
    ///
    /// Reads the head and the tail of the log, not the tail alone: missing-DLL
    /// (`import_dll`) and backend-init failures are head-of-log events, and a
    /// long session buries them under hours of output a tail-only window never
    /// sees. Runs on a background task to avoid blocking the UI.
    ///
    /// - Parameters:
    ///   - logFileURL: URL to the Wine log file to analyze.
    ///   - exitCode: The Wine process exit code, or `nil` when no process has reported one.
    ///   - classifier: Optional pre-configured classifier. If `nil`, creates one
    ///     with default patterns.
    /// - Returns: A ``CrashDiagnosis`` if the log was readable, or `nil` on failure.
    static func classifyLastRun(
        logFileURL: URL,
        exitCode: Int32?,
        classifier: CrashClassifier? = nil
    ) async -> CrashDiagnosis? {
        await Task.detached(priority: .utility) {
            guard let logText = try? classificationWindow(of: logFileURL), !logText.isEmpty else {
                return nil
            }
            let resolvedClassifier = classifier ?? CrashClassifier()
            return resolvedClassifier.classify(log: logText, exitCode: exitCode)
        }.value
    }

    /// The head and tail of a log, joined into the window classification reads.
    private nonisolated static func classificationWindow(of logFileURL: URL) throws -> String? {
        let maxTailBytes = 256 * 1_024
        let maxHeadBytes = 64 * 1_024
        let maxTailLines = 500
        let maxHeadLines = 200

        let handle = try FileHandle(forReadingFrom: logFileURL)
        defer { try? handle.close() }
        let end = try handle.seekToEnd()

        if end <= UInt64(maxHeadBytes + maxTailBytes) {
            try handle.seek(toOffset: 0)
            let data = try handle.readToEnd() ?? Data()
            guard let text = String(data: data, encoding: .utf8), !text.isEmpty else { return nil }
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            if lines.count <= maxHeadLines + maxTailLines {
                return text
            }
            return (lines.prefix(maxHeadLines) + lines.suffix(maxTailLines)).joined(separator: "\n")
        }

        try handle.seek(toOffset: 0)
        let headData = try handle.read(upToCount: maxHeadBytes) ?? Data()
        var head = String(data: headData, encoding: .utf8) ?? ""
        // Drop the trailing partial line of the head window.
        if let lastNewline = head.lastIndex(of: "\n") {
            head = String(head[..<lastNewline])
        }
        let headLines = head
            .split(separator: "\n", omittingEmptySubsequences: false)
            .prefix(maxHeadLines)

        try handle.seek(toOffset: end - UInt64(maxTailBytes))
        let tailData = try handle.readToEnd() ?? Data()
        var tail = String(data: tailData, encoding: .utf8) ?? ""
        // Drop the leading partial line of the tail window.
        if let firstNewline = tail.firstIndex(of: "\n") {
            tail = String(tail[tail.index(after: firstNewline)...])
        }
        let tailLines = tail
            .split(separator: "\n", omittingEmptySubsequences: false)
            .suffix(maxTailLines)

        return (headLines + tailLines).joined(separator: "\n")
    }
}

// swiftlint:enable type_body_length
