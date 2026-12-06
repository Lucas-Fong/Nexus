import CoreGraphics
import Foundation

public enum WorkspaceEntryMode: String, Codable, CaseIterable, Sendable {
    case automatic
    case floatingBall
    case disabled

    public var title: String {
        switch self {
        case .automatic: "自动"
        case .floatingBall: "悬浮球"
        case .disabled: "关闭"
        }
    }
}

public enum WorkspaceEntryTarget: Equatable, Sendable {
    case notch(Int)
    case floatingBall(Int)

    public var screenIndex: Int {
        switch self {
        case .notch(let index), .floatingBall(let index): index
        }
    }

    public var isFloatingBall: Bool {
        if case .floatingBall = self { return true }
        return false
    }

    public static func resolve(
        mode: WorkspaceEntryMode,
        safeTopInsets: [CGFloat],
        preferredFloatingScreenIndex: Int? = nil
    ) -> Self? {
        guard mode != .disabled, !safeTopInsets.isEmpty else { return nil }
        if mode == .automatic, let index = NotchScreenSelector.preferredScreenIndex(safeTopInsets: safeTopInsets) {
            return .notch(index)
        }
        let index = preferredFloatingScreenIndex ?? 0
        return .floatingBall(safeTopInsets.indices.contains(index) ? index : 0)
    }
}

public enum FloatingBallEdge: String, Codable, Sendable {
    case left, right, bottom, top
}

public struct FloatingBallPosition: Codable, Equatable, Sendable {
    public let x: CGFloat
    public let y: CGFloat
    public let edge: FloatingBallEdge?

    public init(x: CGFloat, y: CGFloat, edge: FloatingBallEdge? = nil) {
        self.x = x
        self.y = y
        self.edge = edge
    }
}

public enum FloatingBallAnchor: String, CaseIterable, Sendable {
    case topLeft, top, topRight, left, right, bottomLeft, bottom, bottomRight

    public var title: String {
        switch self {
        case .topLeft: "左上"
        case .top: "上方居中"
        case .topRight: "右上"
        case .left: "左侧居中"
        case .right: "右侧居中"
        case .bottomLeft: "左下"
        case .bottom: "下方居中"
        case .bottomRight: "右下"
        }
    }

    public var position: FloatingBallPosition {
        switch self {
        case .topLeft: FloatingBallPosition(x: 0, y: 1, edge: .left)
        case .top: FloatingBallPosition(x: 0.5, y: 1, edge: .top)
        case .topRight: FloatingBallPosition(x: 1, y: 1, edge: .right)
        case .left: FloatingBallPosition(x: 0, y: 0.5, edge: .left)
        case .right: FloatingBallPosition(x: 1, y: 0.5, edge: .right)
        case .bottomLeft: FloatingBallPosition(x: 0, y: 0, edge: .left)
        case .bottom: FloatingBallPosition(x: 0.5, y: 0, edge: .bottom)
        case .bottomRight: FloatingBallPosition(x: 1, y: 0, edge: .right)
        }
    }
}

public enum FloatingBallLayout {
    private static let diameter: CGFloat = 44
    private static let screenMargin: CGFloat = 12
    private static let cardGap: CGFloat = 6
    private static let dockDistance: CGFloat = 44
    private static let dockedVisibleFraction: CGFloat = 0.42

    public static func ballFrame(in visibleFrame: CGRect, position: FloatingBallPosition) -> CGRect {
        let size = ballSize(in: visibleFrame)
        let travel = movementArea(in: visibleFrame, diameter: size)
        let x = min(1, max(0, position.x.isFinite ? position.x : 1))
        let y = min(1, max(0, position.y.isFinite ? position.y : 0))
        var frame = CGRect(
            x: travel.minX + x * travel.width - size / 2,
            y: travel.minY + y * travel.height - size / 2,
            width: size,
            height: size
        )
        switch position.edge {
        case .left: frame.origin.x = visibleFrame.minX
        case .right: frame.origin.x = visibleFrame.maxX - size
        case .bottom: frame.origin.y = visibleFrame.minY
        case .top: frame.origin.y = visibleFrame.maxY - size
        case nil: break
        }
        return frame
    }

    public static func triggerFrame(in visibleFrame: CGRect, position: FloatingBallPosition, isRevealed: Bool) -> CGRect {
        let frame = ballFrame(in: visibleFrame, position: position)
        guard !isRevealed, let edge = position.edge else { return frame }
        let exposedDepth = min(frame.width, max(1, (frame.width * dockedVisibleFraction).rounded()))
        switch edge {
        case .left:
            return CGRect(x: frame.minX, y: frame.minY, width: exposedDepth, height: frame.height)
        case .right:
            return CGRect(x: frame.maxX - exposedDepth, y: frame.minY, width: exposedDepth, height: frame.height)
        case .bottom:
            return CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: exposedDepth)
        case .top:
            return CGRect(x: frame.minX, y: frame.maxY - exposedDepth, width: frame.width, height: exposedDepth)
        }
    }

    public static func settledPosition(ofCenter center: CGPoint, in visibleFrame: CGRect) -> FloatingBallPosition {
        let position = position(ofCenter: center, in: visibleFrame)
        let distances: [(edge: FloatingBallEdge, distance: CGFloat)] = [
            (.left, center.x - visibleFrame.minX),
            (.right, visibleFrame.maxX - center.x),
            (.bottom, center.y - visibleFrame.minY),
            (.top, visibleFrame.maxY - center.y)
        ]
        guard let nearest = distances.min(by: { $0.distance < $1.distance }), nearest.distance <= dockDistance else {
            return position
        }
        switch nearest.edge {
        case .left: return FloatingBallPosition(x: 0, y: position.y, edge: .left)
        case .right: return FloatingBallPosition(x: 1, y: position.y, edge: .right)
        case .bottom: return FloatingBallPosition(x: position.x, y: 0, edge: .bottom)
        case .top: return FloatingBallPosition(x: position.x, y: 1, edge: .top)
        }
    }

    public static func position(ofCenter center: CGPoint, in visibleFrame: CGRect) -> FloatingBallPosition {
        let travel = movementArea(in: visibleFrame, diameter: ballSize(in: visibleFrame))
        return FloatingBallPosition(
            x: travel.width > 0 ? min(1, max(0, (center.x - travel.minX) / travel.width)) : 0.5,
            y: travel.height > 0 ? min(1, max(0, (center.y - travel.minY) / travel.height)) : 0.5
        )
    }

    public static func cardFrame(in visibleFrame: CGRect, ballFrame: CGRect, preferredSize: CGSize) -> CGRect {
        let width = min(preferredSize.width, visibleFrame.width)
        let height = min(preferredSize.height, visibleFrame.height)
        let roomOnLeft = ballFrame.minX - cardGap - visibleFrame.minX
        let roomOnRight = visibleFrame.maxX - ballFrame.maxX - cardGap
        let roomBelow = ballFrame.minY - cardGap - visibleFrame.minY
        let roomAbove = visibleFrame.maxY - ballFrame.maxY - cardGap

        let horizontal = CGPoint(
            x: roomOnRight > roomOnLeft ? ballFrame.maxX + cardGap : ballFrame.minX - cardGap - width,
            y: ballFrame.midY - height / 2
        )
        let vertical = CGPoint(
            x: ballFrame.midX - width / 2,
            y: roomAbove > roomBelow ? ballFrame.maxY + cardGap : ballFrame.minY - cardGap - height
        )
        let frameForOrigin: (CGPoint) -> CGRect = { origin in
            CGRect(
                x: min(visibleFrame.maxX - width, max(visibleFrame.minX, origin.x)),
                y: min(visibleFrame.maxY - height, max(visibleFrame.minY, origin.y)),
                width: width,
                height: height
            )
        }
        let horizontalFrame = frameForOrigin(horizontal)
        if max(roomOnLeft, roomOnRight) >= width { return horizontalFrame }
        let verticalFrame = frameForOrigin(vertical)
        if max(roomAbove, roomBelow) >= height { return verticalFrame }

        let horizontalOverlap = horizontalFrame.intersection(ballFrame)
        let verticalOverlap = verticalFrame.intersection(ballFrame)
        return horizontalOverlap.width * horizontalOverlap.height <= verticalOverlap.width * verticalOverlap.height
            ? horizontalFrame : verticalFrame
    }

    private static func ballSize(in visibleFrame: CGRect) -> CGFloat {
        min(diameter, visibleFrame.width, visibleFrame.height)
    }

    private static func movementArea(in visibleFrame: CGRect, diameter: CGFloat) -> CGRect {
        let xInset = min(diameter / 2 + screenMargin, visibleFrame.width / 2)
        let yInset = min(diameter / 2 + screenMargin, visibleFrame.height / 2)
        return CGRect(
            x: visibleFrame.minX + xInset,
            y: visibleFrame.minY + yInset,
            width: max(0, visibleFrame.width - 2 * xInset),
            height: max(0, visibleFrame.height - 2 * yInset)
        )
    }
}
