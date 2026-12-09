public struct ScratchpadCmdArgs: CmdArgs {
    public var commonState: CmdArgsCommonState
    public var action: Lateinit<Action> = .uninitialized

    public enum Action: String, CaseIterable, Sendable {
        case stash, toggle
        case `return`
        case tileHere = "tile-here"
    }

    public static let parser: CmdParser<Self> = .init(
        kind: .scratchpad,
        allowInConfig: true,
        help: "Usage: scratchpad stash [--window-id <window-id>] | scratchpad toggle | scratchpad return | scratchpad tile-here\nStash a floating or tiled window, then summon it as a float.",
        flags: ["--window-id": optionalWindowIdFlag()],
        posArgs: [newMandatoryPosArgParser(\.action, parseScratchpadAction, placeholder: Action.unionLiteral)],
    )

    init(rawArgs: StrArrSlice) { commonState = .init(rawArgs) }
}

func parseScratchpadCmdArgs(_ args: StrArrSlice) -> ParsedCmd<ScratchpadCmdArgs> {
    parseSpecificCmdArgs(ScratchpadCmdArgs(rawArgs: args), args)
        .filterNot("--window-id is only available for stash") { $0.windowId != nil && $0.action.val != .stash }
}

private func parseScratchpadAction(i: PosArgParserInput) -> ParsedCliArgs<ScratchpadCmdArgs.Action> {
    .init(parseEnum(i.arg, ScratchpadCmdArgs.Action.self), advanceBy: 1)
}
