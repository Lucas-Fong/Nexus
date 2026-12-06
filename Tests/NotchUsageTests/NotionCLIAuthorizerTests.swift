import Foundation
import NotchUsageCore

@MainActor
enum NotionCLIAuthorizerTests {
    static func run() async {
        await TestCase.run("Notion CLI 授权：先登录再读取 Token，且只返回规范化结果") {
            let runner = RecordingNotionCLIRunner(results: [
                .success(Data()),
                .success(Data("  ntn_access_token  \n".utf8))
            ])
            let authorizer = NotionCLIAuthorizer(runner: runner)
            let token = try await authorizer.authorize()
            TestCase.expectEqual(token, "ntn_access_token")
            TestCase.expectEqual(await runner.commands, [.login, .readToken])
        }

        await TestCase.run("Notion CLI 授权：空 Token 与进程失败都不会伪装成已授权") {
            let emptyToken = NotionCLIAuthorizer(runner: RecordingNotionCLIRunner(results: [
                .success(Data()),
                .success(Data(" \n".utf8))
            ]))
            do {
                _ = try await emptyToken.authorize()
                TestCase.expectEqual(true, false)
            } catch let error as NotionCLIAuthorizerError {
                TestCase.expectEqual(error, .missingToken)
            }

            let failedLogin = NotionCLIAuthorizer(runner: RecordingNotionCLIRunner(results: [
                .failure(.launchFailed)
            ]))
            do {
                _ = try await failedLogin.authorize()
                TestCase.expectEqual(true, false)
            } catch let error as NotionCLIAuthorizerError {
                TestCase.expectEqual(error, .loginFailed)
                TestCase.expectEqual(String(describing: error).contains("ntn_access_token"), false)
            }
        }
    }
}

private actor RecordingNotionCLIRunner: NotionCLIProcessRunning {
    let results: [Result<Data, NotionCLIProcessRunnerError>]
    private(set) var commands: [NotionCLICommand] = []

    init(results: [Result<Data, NotionCLIProcessRunnerError>]) {
        self.results = results
    }

    func run(_ command: NotionCLICommand) async throws -> Data {
        commands.append(command)
        let index = commands.count - 1
        guard results.indices.contains(index) else { throw NotionCLIProcessRunnerError.failedExit }
        return try results[index].get()
    }
}
