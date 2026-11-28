import SwiftUI

/// 设置页的修改密码流程：旧密码 → 新组合 → 再次输入新组合。
struct VaultPasswordChangeView: View {
    @Environment(VaultStore.self) private var vault
    @Environment(\.dismiss) private var dismiss

    private enum Step: Int {
        case verifyOld
        case newCombo
        case confirmNew
        case done
    }

    @State private var step: Step = .verifyOld
    @State private var left = 0
    @State private var right = 0
    @State private var newCombo: (a: Int, b: Int)?
    @State private var errorText: String?
    @State private var lockedSeconds = 0

    var body: some View {
        GeometryReader { proxy in
            // 与登录页一致：左盘（小）直径按可用宽度收敛，右盘（大）放大到 150%。
            let small = min((proxy.size.width - Theme.Spacing.page * 2) / 2.4, 150)
            let large = small * 1.5
            let iconSize = min(max(proxy.size.width * 0.15, 52), 84) * 1.5

            ScrollView {
                VStack(spacing: 0) {
                    Spacer(minLength: Theme.Spacing.lg)

                    // 上区：图标 + 标题（副标题并入下区提示条）
                    VStack(spacing: Theme.Spacing.md) {
                        headerIcon(iconSize)
                        Text(titleText)
                            .font(Theme.Typography.title)
                            .foregroundStyle(Theme.Text.primary)
                    }

                    Spacer(minLength: Theme.Spacing.lg)

                    // 中区：密码盘
                    dials(small: small, large: large)

                    Spacer(minLength: Theme.Spacing.lg)

                    // 下区：常驻提示条 + 主按钮 + 固定高度的「重来」槽位
                    VStack(spacing: Theme.Spacing.lg) {
                        hintBar
                        actionArea
                        redoSlot
                    }

                    Spacer(minLength: Theme.Spacing.lg)
                }
                .frame(minHeight: proxy.size.height)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, Theme.Spacing.page)
                .padding(.top, Theme.Spacing.xl)
                .padding(.bottom, Theme.Spacing.xl)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(Theme.Surface.base.ignoresSafeArea())
        .navigationTitle("修改密码".localized)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            lockedSeconds = VaultLockPolicy.remainingSeconds()
        }
        .task {
            while !Task.isCancelled {
                lockedSeconds = VaultLockPolicy.remainingSeconds()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// 上区图标：与登录页一致直接展示 icon_vault，完成步骤换成勾章。
    @ViewBuilder
    private func headerIcon(_ size: CGFloat) -> some View {
        if step == .done {
            Image(systemName: "checkmark.seal.fill")
                .resizable()
                .scaledToFit()
                .foregroundStyle(Theme.State.success)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            Image("icon_vault")
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }

    /// 错落双盘：与登录页同一套几何——左盘（小）居左上、右盘（大，150%）居右下，
    /// 水平交叠、垂直下沉形成错落。
    private func dials(small: CGFloat, large: CGFloat) -> some View {
        let overlap = small * 0.30
        let drop = (large - small) * 0.6 + 80

        return HStack(alignment: .top, spacing: -overlap) {
            DialView(
                label: "左盘 A · 0–%@".localized(VaultCredentials.leftMaxDialValue),
                count: VaultCredentials.leftDialCount,
                value: $left,
                isEnabled: step != .done && lockedSeconds == 0,
                diameter: small
            ) {
                errorText = nil
            }

            DialView(
                label: "右盘 B · 0–%@".localized(VaultCredentials.rightMaxDialValue),
                count: VaultCredentials.rightDialCount,
                value: $right,
                isEnabled: step != .done && lockedSeconds == 0,
                diameter: large
            ) {
                errorText = nil
            }
            .offset(y: drop)
        }
        .padding(.bottom, drop)
    }

    /// 按钮上方常驻提示条：与登录页同款（inset 面、最小高 44）。
    /// 默认显示当前步骤副标题；锁定 / 完成 / 出错时切换为对应提示。
    private var hintBar: some View {
        let message: String?
        let tone: Color

        if lockedSeconds > 0 {
            message = "已锁定，请在 %@ 后重试".localized(lockedText)
            tone = Theme.State.danger
        } else if step == .done {
            message = "新密码为：左盘 %@ / 右盘 %@。请立即记下。"
                .localized(newCombo?.a ?? 0, newCombo?.b ?? 0)
            tone = Theme.State.success
        } else if let errorText {
            message = errorText
            tone = Theme.State.danger
        } else {
            message = nil
            tone = Theme.Text.secondary
        }

        let text = message ?? subtitleText

        return Text(text)
            .font(Theme.Typography.body)
            .foregroundStyle(tone)
            .multilineTextAlignment(.center)
            .frame(minHeight: 44)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Theme.Spacing.lg)
            .padding(.vertical, Theme.Spacing.sm)
            .neuSurface(.inset, cornerRadius: Theme.Radius.card)
    }

    @ViewBuilder
    private var actionArea: some View {
        switch step {
        case .verifyOld:
            Button {
                verifyOld()
            } label: {
                Label("验证旧密码".localized, systemImage: "lock.open")
            }
            .buttonStyle(NeuPillButtonStyle(horizontalPadding: Theme.Spacing.xxl))
            .opacity(lockedSeconds > 0 ? 0.7 : 1)
            .disabled(lockedSeconds > 0)

        case .newCombo:
            Button {
                newCombo = (left, right)
                step = .confirmNew
                left = 0
                right = 0
                errorText = nil
            } label: {
                Label("下一步".localized, systemImage: "arrow.right")
            }
            .buttonStyle(NeuPillButtonStyle(horizontalPadding: Theme.Spacing.xxl))

        case .confirmNew:
            Button {
                confirmNew()
            } label: {
                Label("保存新密码".localized, systemImage: "checkmark")
            }
            .buttonStyle(NeuPillButtonStyle(horizontalPadding: Theme.Spacing.lg))

        case .done:
            Button("完成".localized) { dismiss() }
                .buttonStyle(NeuPillButtonStyle(horizontalPadding: Theme.Spacing.xxl))
        }
    }

    /// 主按钮下方固定高度的「重来」槽位：仅再次输入步骤填入按钮，
    /// 其余步骤保持占位，避免主按钮位置随步骤跳动。
    private var redoSlot: some View {
        VStack(spacing: 0) {
            if step == .confirmNew {
                Button {
                    step = .newCombo
                    newCombo = nil
                    left = 0
                    right = 0
                    errorText = nil
                } label: {
                    Label("重来".localized, systemImage: "arrow.counterclockwise")
                }
                .buttonStyle(NeuTextButtonStyle())
            }
        }
        .frame(height: 48)
    }

    // MARK: - 文案

    private var titleText: String {
        switch step {
        case .verifyOld: "验证旧密码".localized
        case .newCombo, .confirmNew: "设置新密码".localized
        case .done: "密码已更新".localized
        }
    }

    private var subtitleText: String {
        switch step {
        case .verifyOld: "先输入当前两个密码盘的位置".localized
        case .newCombo: "选择新的组合".localized
        case .confirmNew: "再输入一次新组合".localized
        case .done: "旧组合已失效".localized
        }
    }

    private var lockedText: String {
        String(format: "%02d:%02d", lockedSeconds / 60, lockedSeconds % 60)
    }

    // MARK: - 动作

    private func verifyOld() {
        switch vault.verifyPassword(a: left, b: right) {
        case .success:
            step = .newCombo
            left = 0
            right = 0
            errorText = nil
        case .wrong(let remaining):
            errorText = "密码不对，还剩 %@ 次".localized(remaining)
            left = 0
            right = 0
        case .locked(let seconds):
            lockedSeconds = seconds
            errorText = nil
            left = 0
            right = 0
        }
    }

    private func confirmNew() {
        guard let newCombo else {
            step = .newCombo
            return
        }
        guard newCombo.a == left, newCombo.b == right else {
            errorText = "两次组合不一致，请重新设置".localized
            step = .newCombo
            self.newCombo = nil
            left = 0
            right = 0
            return
        }
        guard vault.verifyOnly(a: newCombo.a, b: newCombo.b) == false else {
            errorText = "新组合不能与旧密码相同".localized
            step = .newCombo
            self.newCombo = nil
            left = 0
            right = 0
            return
        }

        do {
            try vault.configure(a: newCombo.a, b: newCombo.b)
            step = .done
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } catch {
            errorText = error.localizedDescription
        }
    }
}

#Preview {
    NavigationStack {
        VaultPasswordChangeView()
            .environment(VaultStore())
    }
}
