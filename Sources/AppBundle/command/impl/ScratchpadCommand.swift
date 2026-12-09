import Common

struct ScratchpadCommand: Command {
    let args: ScratchpadCmdArgs
    let shouldResetClosedWindowsCache = false

    func run(_ env: CmdEnv, _ io: CmdIo) async throws -> Bool {
        guard config.scratchpadEnabled else {
            return io.err("Enable scratchpad-enabled in your WinMuxX configuration first.")
        }
        let action = args.action.val
        if action == .stash {
            guard let target = args.resolveTargetOrReportError(env, io) else { return false }
            return try await runtime.scratchpad.perform(action, target: target.windowOrNil, io: io)
        }
        return try await runtime.scratchpad.perform(action, target: nil, io: io)
    }
}
