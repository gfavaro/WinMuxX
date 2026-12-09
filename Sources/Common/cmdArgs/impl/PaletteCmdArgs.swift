public struct PaletteCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public var recent = false
    public var groupByWorkspace = false
    public static let parser: CmdParser<Self> = .init(
        kind: .palette,
        allowInConfig: true,
        help: """
            USAGE: palette [-h|--help] [--group-by-workspace] [--recent]

            Toggle the window switcher palette: fuzzy-search all windows across all
            workspaces and projects, Enter to jump to the selected window.
            --group-by-workspace groups matching windows under workspace headings.
            --recent orders windows by most recent focus.
            """,
        flags: ["--group-by-workspace": trueBoolFlag(\.groupByWorkspace), "--recent": trueBoolFlag(\.recent)],
        posArgs: [],
    )
}
