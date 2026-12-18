import CoreGraphics

public enum PopupWorkspaceSettingsWindowLayout {
    public static func frame(
        for windowFrame: CGRect,
        isFirstPresentation: Bool,
        visibleFrames: [CGRect],
        targetVisibleFrame: CGRect
    ) -> CGRect {
        if !isFirstPresentation, visibleFrames.contains(where: { $0.contains(windowFrame) }) {
            return windowFrame
        }

        // 使用包含标题栏的窗口外框，换到小屏时只缩减超出可用区域的尺寸。
        let width = min(windowFrame.width, targetVisibleFrame.width)
        let height = min(windowFrame.height, targetVisibleFrame.height)
        return CGRect(
            x: targetVisibleFrame.minX + ((targetVisibleFrame.width - width) / 2).rounded(.down),
            y: targetVisibleFrame.minY + ((targetVisibleFrame.height - height) / 2).rounded(.down),
            width: width,
            height: height
        )
    }
}
