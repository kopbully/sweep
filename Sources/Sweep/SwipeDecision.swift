import SwiftUI

// MARK: - 滑动决策（纯函数，可回归测试）

/// 水平滑动阈值判定：右滑 = 删除，左滑 = 保留，未达阈值回弹。
enum SwipeDecision: Equatable {
    case delete, keep

    static let threshold: CGFloat = 84

    static func resolve(width: CGFloat, threshold: CGFloat = SwipeDecision.threshold) -> SwipeDecision? {
        if width >= threshold { return .delete }
        if width <= -threshold { return .keep }
        return nil
    }
}

// MARK: - 滑动决策行

/// macOS 上的左右滑动决策行：
/// 向右拖露出红色「删除」，超过阈值松手执行删除；
/// 向左拖露出绿色「保留」，超过阈值松手标记保留（不参与删除）。
/// 使用 simultaneousGesture，行内复选框与按钮仍可正常点击。
struct SwipeDecisionRow<Content: View>: View {
    let onDelete: () -> Void
    let onKeep: () -> Void
    var onTap: (() -> Void)? = nil
    @ViewBuilder let content: () -> Content

    @State private var offset: CGFloat = 0
    @State private var dragging = false
    @State private var suppressTapUntil = Date.distantPast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let maxReveal: CGFloat = 148

    var body: some View {
        ZStack(alignment: .leading) {
            revealLayer
            content()
                .offset(x: offset)
                .animation(dragging || reduceMotion ? nil : Motion.quick, value: offset)
                .contentShape(Rectangle())
                .simultaneousGesture(
                    DragGesture(minimumDistance: 10, coordinateSpace: .local)
                        .onChanged { value in
                            let dx = value.translation.width
                            guard abs(dx) > abs(value.translation.height) else { return }
                            dragging = true
                            offset = max(-maxReveal, min(maxReveal, dx))
                        }
                        .onEnded { _ in
                            dragging = false
                            let decision = SwipeDecision.resolve(width: offset)
                            if abs(offset) > 8 {
                                // 拖动刚结束时抑制同时识别的 tap，避免滑动顺带勾选
                                suppressTapUntil = Date().addingTimeInterval(0.3)
                            }
                            withAnimation(reduceMotion ? nil : Motion.quick) { offset = 0 }
                            switch decision {
                            case .delete: onDelete()
                            case .keep: onKeep()
                            case nil: break
                            }
                        }
                )
                .onTapGesture {
                    guard Date() > suppressTapUntil else { return }
                    onTap?()
                }
        }
        .clipped()
    }

    @ViewBuilder
    private var revealLayer: some View {
        let deleteWidth = max(0, min(offset, maxReveal))
        let keepWidth = max(0, min(-offset, maxReveal))
        Color.clear
            .overlay(alignment: .leading) {
                if keepWidth > 0 {
                    let ready = keepWidth >= SwipeDecision.threshold
                    HStack(spacing: 6) {
                        Image(systemName: ready ? "hand.raised.fill" : "hand.raised")
                        Text(ready ? "松手保留" : "左滑保留")
                            .font(Typo.f(Typo.xs, .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .frame(width: keepWidth, height: .infinity, alignment: .leading)
                    .background(Theme.success.opacity(ready ? 1 : 0.75))
                }
            }
            .overlay(alignment: .trailing) {
                if deleteWidth > 0 {
                    let ready = deleteWidth >= SwipeDecision.threshold
                    HStack(spacing: 6) {
                        Image(systemName: ready ? "trash.fill" : "trash")
                        Text(ready ? "松手删除" : "右滑删除")
                            .font(Typo.f(Typo.xs, .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .frame(width: deleteWidth, height: .infinity, alignment: .trailing)
                    .background(Theme.accentDanger.opacity(ready ? 1 : 0.75))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 滑动提示条，放在支持滑动的列表上方。
struct SwipeHintBar: View {
    var body: some View {
        HStack(spacing: Space.s75) {
            Image(systemName: "arrow.left.and.right")
                .font(Typo.f(Typo.xs))
                .foregroundStyle(Theme.accent)
            Text("右滑删除 · 左滑保留")
                .font(Typo.f(Typo.xs, .medium))
                .foregroundStyle(Theme.textPrimary)
            Text("拖过提示条松手生效，未拖过自动回弹；也可继续用勾选批量处理")
                .font(Typo.f(Typo.xs))
                .foregroundStyle(Theme.textSecondary)
            Spacer()
        }
        .padding(.horizontal, Space.s100)
        .padding(.vertical, Space.s50)
        .background(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous).fill(Theme.surfaceRaised))
    }
}
