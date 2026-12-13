import Foundation
import IOKit.pwr_mgt
import NotchUsageCore

@MainActor
enum ScreenAwakeSessionTests {
    static func run() async {
        TestCase.run("暂缓锁屏默认关闭，点击开启一小时，再点关闭") {
            let session = ScreenAwakeSession()
            defer { session.stop() }

            TestCase.expectNil(session.expiresAt)
            let earliestDeadline = Date().addingTimeInterval(3600)
            TestCase.expectEqual(session.toggle(), true)
            TestCase.expectEqual(session.expiresAt.map { $0 >= earliestDeadline } ?? false, true)
            TestCase.expectEqual(
                session.expiresAt.map { $0 <= Date().addingTimeInterval(3600) } ?? false,
                true
            )

            TestCase.expectEqual(session.toggle(), true)
            TestCase.expectNil(session.expiresAt)
        }

        TestCase.run("暂缓锁屏释放失败时保留开启状态，允许重试") {
            var releaseFails = true
            let session = ScreenAwakeSession(releaseAssertion: { id in
                releaseFails ? kIOReturnInternalError : IOPMAssertionRelease(id)
            })
            defer {
                releaseFails = false
                session.stop()
            }

            TestCase.expectEqual(session.toggle(), true)
            let deadline = session.expiresAt
            TestCase.expectEqual(session.toggle(), false)
            TestCase.expectEqual(session.expiresAt, deadline)

            releaseFails = false
            TestCase.expectEqual(session.toggle(), true)
            TestCase.expectNil(session.expiresAt)
        }

        await TestCase.run("暂缓锁屏到期时更新菜单状态") {
            let session = ScreenAwakeSession(duration: 0.1)
            defer { session.stop() }
            let didExpire = AsyncStream<Void>.makeStream()
            session.onChange = {
                if session.expiresAt == nil { didExpire.continuation.yield() }
            }
            defer {
                session.onChange = nil
                didExpire.continuation.finish()
            }

            TestCase.expectEqual(session.toggle(), true)
            let deadline = Task {
                try? await Task.sleep(for: .seconds(2))
                didExpire.continuation.finish()
            }
            defer { deadline.cancel() }

            var changes = didExpire.stream.makeAsyncIterator()
            let expiration: Void? = await changes.next()
            TestCase.expectEqual(expiration != nil, true)
            TestCase.expectNil(session.expiresAt)
        }

        TestCase.run("暂缓锁屏可以被系统事件结束并再次开启") {
            let session = ScreenAwakeSession()
            defer { session.stop() }

            TestCase.expectEqual(session.toggle(), true)
            session.stop()
            session.stop()
            TestCase.expectNil(session.expiresAt)
            TestCase.expectEqual(session.toggle(), true)
            TestCase.expectEqual(session.expiresAt != nil, true)
        }
    }
}
