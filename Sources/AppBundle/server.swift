import AppKit
import Common
import Network
import os

private let activeConnectionCount = OSAllocatedUnfairLock(initialState: 0)

func startUnixSocketServer() {
    if FileManager.default.fileExists(atPath: socketPath) {
        let owner = (try? FileManager.default.attributesOfItem(atPath: socketPath))?[.ownerAccountName] as? String
        guard owner == unixUserName else {
            NSLog("WinMuxX: refusing to replace socket owned by another user at %@", socketPath)
            return
        }
        try? FileManager.default.removeItem(atPath: socketPath)
    }
    let params = NWParameters.tcp
    params.requiredLocalEndpoint = .unix(path: socketPath)
    let listener: NWListener
    do {
        listener = try NWListener(using: params)
    } catch {
        NSLog("WinMuxX: cannot bind socket %@: %@", socketPath, error.localizedDescription)
        return
    }
    listener.stateUpdateHandler = { state in
        if case .ready = state {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: socketPath)
        }
    }
    listener.newConnectionHandler = { connection in
        let active = activeConnectionCount.withLock { count in count += 1; return count }
        guard active <= 64 else { connection.cancel(); return }
        Task {
            defer {
                activeConnectionCount.withLock { $0 -= 1 }
                connection.cancel()
            }
            connection.start(queue: .global())
            await newConnection(connection)
        }
    }
    listener.start(queue: .global())
}

func toggleReleaseServerIfDebug(_ state: EnableCmdArgs.State) async {
    if !isDebug { return }
    let socketFile = socketPath
    let connection = NWConnection(to: NWEndpoint.unix(path: socketFile), using: .tcp)
    defer { connection.cancel() }
    if await connection.startBlocking().error != nil { // Can't connect, WinMuxX.app is not running
        return
    }

    let req = ClientRequest(args: ["enable", state.rawValue], stdin: "", windowId: nil, workspace: nil)
    _ = await connection.writeAtomic(req)
    _ = await connection.readNonAtomic()
}

private let serverVersionAndHash = "\(winMuxAppVersion) \(gitHash)"

private func newConnection(_ connection: NWConnection) async { // todo add exit codes
    func answerToClient(exitCode: Int32, stdout: String = "", stderr: String = "") async {
        let ans = ServerAnswer(exitCode: exitCode, stdout: stdout, stderr: stderr, serverVersionAndHash: serverVersionAndHash)
        await answerToClient(ans)
    }
    func answerToClient(_ ans: ServerAnswer) async {
        _ = await connection.writeAtomic(ans)
    }
    var requestCount = 0
    while true {
        requestCount += 1
        if requestCount > 1000 {
            await answerToClient(exitCode: 1, stderr: "Too many requests on one connection")
            return
        }
        let rawRequest: Data
        switch await connection.readNonAtomic(timeout: .seconds(30)) {
            case .success(let _rawRequest): rawRequest = _rawRequest
            case .failure(let error):
                await answerToClient(exitCode: 1, stderr: "Error: \(error)")
                return
        }
        let request: ClientRequest
        switch ClientRequest.decodeJson(rawRequest) {
            case .success(let _request): request = _request
            case .failure(let error):
                await answerToClient(
                    exitCode: 1,
                    stderr: """
                        Can't parse request '\(String(describing: String(data: rawRequest, encoding: .utf8)).singleQuoted)'.
                        Error: \(error)
                        """,
                )
                continue
        }
        // Subscribe has no Command impl, but it is still gated like every other
        // request: a disabled server streams nothing.
        let isSubscribe = request.args.first == "subscribe"
        let (command, help, err) = isSubscribe ? (nil, nil, nil) : parseCommand(request.args).unwrap()
        guard let token: RunSessionGuard = await .isServerEnabled(orIsEnableCommand: command) else {
            await answerToClient(
                exitCode: 1,
                stderr: "\(winMuxAppName) server is disabled and doesn't accept commands. " +
                    "You can use 'winmuxx enable on' to enable the server",
            )
            continue
        }
        if isSubscribe {
            switch parseSubscribeCmdArgs(request.args.slice(1...).orDie()) {
                case .cmd(let subscribeArgs): await handleSubscribeAndWaitTillError(connection, subscribeArgs)
                case .help(let help): await answerToClient(exitCode: 0, stdout: help)
                case .failure(let err): await answerToClient(exitCode: 1, stderr: err)
            }
            continue
        }
        if let help {
            await answerToClient(exitCode: 0, stdout: help)
            continue
        }
        if let err {
            await answerToClient(exitCode: 1, stderr: err)
            continue
        }
        if command?.isExec == true {
            await answerToClient(exitCode: 1, stderr: "exec-and-forget is prohibited in CLI")
            continue
        }
        if let command {
            let _answer: Result<ServerAnswer, Error> = await Result {
                try await runCommandSession(
                    .socketServer(command.args),
                    token,
                    isQuery: command.isQuery || command.isPresentation,
                    shouldSchedulePostRefresh: !command.canSkipPostCommandRefresh
                ) { () throws in
                    let env = CmdEnv.init(
                        windowId: request.windowId.flatMap { $0 },
                        workspaceName: request.workspace.flatMap { $0 },
                        isSocketOriginated: true,
                    )
                    let cmdResult = try await command.run(env, CmdStdin(request.stdin))
                    return ServerAnswer(
                        exitCode: cmdResult.exitCode,
                        stdout: cmdResult.stdout.joined(separator: "\n"),
                        stderr: cmdResult.stderr.joined(separator: "\n"),
                        serverVersionAndHash: serverVersionAndHash,
                    )
                }
            }
            var answer = _answer.getOrNil() ??
                ServerAnswer(
                    exitCode: 1,
                    stderr: "Fail to await main thread. \(_answer.failureOrNil?.localizedDescription ?? "")",
                    serverVersionAndHash: serverVersionAndHash,
                )
            if request.windowId == nil || request.workspace == nil {
                answer.stderr += "\n\nWinMuxX client has sent incomplete JSON request. 'windowId' or/and 'workspace' fields are missing. Please forward WINMUX_WINDOW_ID and WINMUX_WORKSPACE to these JSON fields. If the appropriate environment variables are empty, pass explicit 'null' in the JSON."
            }
            await answerToClient(answer)
            continue
        }
        die("Unreachable")
    }
}
