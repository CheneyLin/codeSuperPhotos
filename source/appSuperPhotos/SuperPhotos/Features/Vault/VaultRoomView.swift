import SwiftUI
import UIKit

/// 保险箱内容展示方式：照片墙（三列紧密网格）/ 时间线（按日期分组、左轴右图）。
enum VaultDisplayMode: String {
    case wall
    case timeline
}

/// 保险箱房间：解锁后的内容区。
struct VaultRoomView: View {
    @Environment(VaultStore.self) private var vault
    @Environment(StatisticsService.self) private var statistics
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.appReduceMotion) private var appReduceMotion

    private var reduceMotion: Bool { systemReduceMotion || appReduceMotion }

    @State private var selectedIDs: Set<UUID> = []
    /// 是否处于选择模式。与「全选/选择」动作区分开：进入后每个 item 显示勾选圆框，
    /// 点击 item 由「全屏预览」改为「切换选中」；「选择」入口即选中集合为空的选择模式。
    @State private var isSelectionMode = false
    @State private var isMoreMenuPresented = false
    @State private var displayMode: VaultDisplayMode = .wall
    @State private var fullscreenRequest: VaultFullscreenRequest?
    @State private var exportRequest: VaultExportRequest?
    @State private var exportTemporaryDirectories: [URL] = []
    @State private var isDeleteConfirmPresented = false
    @State private var toastMessage: ToastMessage?

    private let columns = Array(
        repeating: GridItem(.flexible(), spacing: 0),
        count: Theme.VaultGrid.columnCount
    )

    /// 时间线按拍摄日期（回退入库日期）分组，组内保持清单的倒序。
    private var timelineSections: [VaultTimelineSection] {
        var grouped: [Date: [VaultRecord]] = [:]
        for record in vault.records {
            let date = record.capturedAt ?? record.addedAt
            let day = Calendar.current.startOfDay(for: date)
            grouped[day, default: []].append(record)
        }
        return grouped.keys.sorted(by: >).map { day in
            VaultTimelineSection(
                id: day,
                title: VaultRecord.dateTitle(for: day),
                records: grouped[day] ?? []
            )
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header

            if pendingRemovalCount > 0 {
                pendingBanner
            }

            if vault.records.isEmpty {
                emptyState
            } else {
                switch displayMode {
                case .wall:
                    wallGrid
                case .timeline:
                    timelineList
                }
            }

            if isSelectionMode {
                selectionToolbar
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background(Theme.Surface.base.ignoresSafeArea())
        .overlay(alignment: .topTrailing) {
            // popup 与关闭遮罩同层：菜单在遮罩之上，点菜单外区域关闭。
            if isMoreMenuPresented {
                ZStack(alignment: .topTrailing) {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { closeMoreMenu() }

                    moreMenu
                        .padding(.trailing, Theme.Spacing.page)
                        .padding(.top, Theme.Spacing.md + Theme.Metrics.minTouchTarget + Theme.Spacing.sm)
                }
            }
        }
        .fullScreenCover(item: $fullscreenRequest) { request in
            VaultFullscreenView(
                records: vault.records,
                startID: request.id,
                onClose: { fullscreenRequest = nil }
            )
        }
        .sheet(item: $exportRequest, onDismiss: {
            cleanupExportTemporaries()
        }) { request in
            ShareSheet(items: request.urls)
        }
        .alert("永久删除保险箱副本？".localized, isPresented: $isDeleteConfirmPresented) {
            Button("取消".localized, role: .cancel) {}
            Button("永久删除".localized, role: .destructive) {
                vault.permanentDelete(ids: Array(selectedIDs))
                finishSelection()
                toastMessage = ToastMessage(
                    text: "已永久删除保险箱副本，系统『最近删除』不受影响".localized,
                    kind: .warning
                )
            }
        } message: {
            Text("只删除 App 内的副本与清单，不触碰系统相簿。原件已在入库时移入系统『最近删除』。".localized)
        }
        .toast($toastMessage, topPadding: 72)
    }

    // MARK: - 头部

    private var header: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text("私密保险箱".localized)
                    .font(Theme.Typography.title)
                    .foregroundStyle(Theme.Text.primary)
                Text("%@ 件 · %@".localized(vault.records.count, VaultLimits.readableBytes(vault.totalBytes)))
                    .font(Theme.Typography.caption.monospacedDigit())
                    .foregroundStyle(Theme.Text.secondary)
            }

            Spacer()

            if !vault.records.isEmpty {
                Button {
                    withAnimation(Theme.Motion.animation(.fast, reduceMotion: reduceMotion)) {
                        isMoreMenuPresented.toggle()
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .buttonStyle(.neuIcon)
                .accessibilityLabel("更多".localized)
            }

            Button {
                vault.lock()
                dismiss()
            } label: {
                Image(systemName: "lock.fill")
            }
            .buttonStyle(.neuIcon)
            .accessibilityLabel("锁上并退出".localized)
        }
        .padding(.horizontal, Theme.Spacing.page)
        .padding(.vertical, Theme.Spacing.md)
        .background(Theme.Surface.base)
    }

    /// 右上角 popup 菜单：全选 / 选择 / 展示模式（照片墙、时间线）。
    private var moreMenu: some View {
        VStack(alignment: .leading, spacing: 0) {
            menuRow(
                title: "全选".localized,
                symbol: "checkmark.rectangle.stack",
                isCurrent: false
            ) {
                selectAll()
            }
            menuRow(
                title: "选择".localized,
                symbol: "checkmark.circle",
                isCurrent: false
            ) {
                beginSelection()
            }

            Divider()
                .padding(.vertical, Theme.Spacing.xs)

            Text("展示模式".localized)
                .font(Theme.Typography.caption)
                .foregroundStyle(Theme.Text.tertiary)
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.bottom, Theme.Spacing.xs)

            menuRow(
                title: "照片墙".localized,
                symbol: "square.grid.2x2",
                isCurrent: displayMode == .wall
            ) {
                setDisplayMode(.wall)
            }
            menuRow(
                title: "时间线".localized,
                symbol: "list.bullet.indent",
                isCurrent: displayMode == .timeline
            ) {
                setDisplayMode(.timeline)
            }
        }
        .padding(.vertical, Theme.Spacing.sm)
        .frame(width: 176, alignment: .leading)
        .neuSurface(.raised, cornerRadius: Theme.Radius.card)
    }

    @ViewBuilder
    private func menuRow(
        title: String,
        symbol: String,
        isCurrent: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: Theme.Spacing.sm) {
                Image(systemName: symbol)
                    .frame(width: 20, alignment: .center)
                Text(title)
                Spacer(minLength: Theme.Spacing.sm)
                if isCurrent {
                    Image(systemName: "checkmark")
                        .foregroundStyle(Theme.Accent.brass)
                }
            }
            .font(Theme.Typography.body)
            .foregroundStyle(Theme.Text.primary)
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.vertical, Theme.Spacing.sm)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func closeMoreMenu() {
        withAnimation(Theme.Motion.animation(.fast, reduceMotion: reduceMotion)) {
            isMoreMenuPresented = false
        }
    }

    private func selectAll() {
        withAnimation(Theme.Motion.animation(.fast, reduceMotion: reduceMotion)) {
            isSelectionMode = true
            selectedIDs = Set(vault.records.map(\.id))
            isMoreMenuPresented = false
        }
    }

    private func beginSelection() {
        withAnimation(Theme.Motion.animation(.fast, reduceMotion: reduceMotion)) {
            isSelectionMode = true
            selectedIDs.removeAll()
            isMoreMenuPresented = false
        }
    }

    private func finishSelection() {
        withAnimation(Theme.Motion.animation(.fast, reduceMotion: reduceMotion)) {
            isSelectionMode = false
            selectedIDs.removeAll()
        }
    }

    private func setDisplayMode(_ mode: VaultDisplayMode) {
        withAnimation(Theme.Motion.animation(.fast, reduceMotion: reduceMotion)) {
            displayMode = mode
            isMoreMenuPresented = false
        }
    }

    // MARK: - 内容

    private var pendingRemovalCount: Int {
        vault.records.filter(\.pendingRemoval).count
    }

    private var pendingBanner: some View {
        HStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.State.danger)

            Text("有 %@ 件原件仍在系统相簿".localized(pendingRemovalCount))
                .font(Theme.Typography.caption)
                .foregroundStyle(Theme.Text.primary)

            Spacer()

            Button("重试移出".localized) {
                Task {
                    let count = await vault.retryPendingRemoval()
                    if count > 0 {
                        toastMessage = ToastMessage(text: "已移出 %@ 件原件".localized(count), kind: .success)
                    } else {
                        toastMessage = ToastMessage(text: "仍未移出，请稍后再试".localized, kind: .warning)
                    }
                }
            }
            .buttonStyle(NeuTextButtonStyle(font: Theme.Typography.caption.weight(.semibold)))
        }
        .padding(.horizontal, Theme.Spacing.page)
        .padding(.vertical, Theme.Spacing.sm)
        .background(Theme.Surface.sunken)
    }

    private var emptyState: some View {
        VStack(spacing: Theme.Spacing.md) {
            Image(systemName: "shippingbox")
                .font(.system(size: 30, weight: .regular))
                .foregroundStyle(Theme.Text.tertiary)
            Text("保险箱还是空的".localized)
                .font(Theme.Typography.headline)
                .foregroundStyle(Theme.Text.primary)
            Text("在首页把照片存入保险箱，原件会从系统相簿移入『最近删除』。".localized)
                .font(Theme.Typography.caption)
                .foregroundStyle(Theme.Text.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, Theme.Spacing.xxl)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 时间线

    private var timelineList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.Spacing.lg) {
                ForEach(timelineSections) { section in
                    timelineSection(section)
                }
            }
            .padding(.horizontal, Theme.Spacing.page)
            .padding(.vertical, Theme.Spacing.md)
        }
    }

    private func timelineSection(_ section: VaultTimelineSection) -> some View {
        HStack(alignment: .top, spacing: Theme.Spacing.md) {
            // 左侧时间线轴：圆点 + 贯穿竖线。
            VStack(spacing: Theme.Spacing.xs) {
                Circle()
                    .fill(Theme.Accent.brass)
                    .frame(width: 9, height: 9)
                    .padding(.top, 5)
                Rectangle()
                    .fill(Theme.Accent.brass.opacity(0.35))
                    .frame(width: 1.5)
                    .frame(maxHeight: .infinity)
            }
            .frame(width: 10)

            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                Text(section.title)
                    .font(Theme.Typography.headline)
                    .foregroundStyle(Theme.Text.primary)

                ForEach(section.records) { record in
                    timelineItem(record)
                }
            }
        }
    }

    private func timelineItem(_ record: VaultRecord) -> some View {
        let isSelected = selectedIDs.contains(record.id)

        return Button {
            if isSelectionMode {
                toggleSelection(record.id)
            } else {
                fullscreenRequest = VaultFullscreenRequest(id: record.id)
            }
        } label: {
            ZStack(alignment: .bottomLeading) {
                VaultTimelineThumbnail(record: record)

                VaultMediaBadge(kind: record.mediaKind)
                    .padding(Theme.Spacing.sm)
                    .fixedSize()
                    .zIndex(1)
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                        .strokeBorder(Theme.Accent.brass, lineWidth: 3)
                }
            }
            .overlay(alignment: .topTrailing) {
                if isSelectionMode {
                    VaultSelectionCheck(isSelected: isSelected)
                        .padding(Theme.Spacing.sm)
                        .zIndex(2)
                }
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                restore(ids: [record.id])
            } label: {
                Label("取出到相册".localized, systemImage: "arrow.up.forward.app")
            }
            Button {
                export(ids: [record.id])
            } label: {
                Label("导出".localized, systemImage: "square.and.arrow.up")
            }
            Button {
                isSelectionMode = true
                selectedIDs.insert(record.id)
            } label: {
                Label("选择".localized, systemImage: "checkmark.circle")
            }
            Divider()
            Button(role: .destructive) {
                selectedIDs = [record.id]
                isSelectionMode = true
                isDeleteConfirmPresented = true
            } label: {
                Label("永久删除副本".localized, systemImage: "trash")
            }
        }
    }

    private var wallGrid: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 0) {
                ForEach(vault.records) { record in
                    gridItem(record)
                }
            }
            .overlay {
                VaultGridSeparators(itemCount: vault.records.count)
            }
        }
    }

    private func gridItem(_ record: VaultRecord) -> some View {
        let isSelected = selectedIDs.contains(record.id)

        return Button {
            if isSelectionMode {
                toggleSelection(record.id)
            } else {
                fullscreenRequest = VaultFullscreenRequest(id: record.id)
            }
        } label: {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    VaultThumbnailView(record: record)
                }
                .clipped()
                .overlay {
                    if isSelected {
                        Rectangle()
                            .strokeBorder(Theme.Accent.brass, lineWidth: 3)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    VaultMediaBadge(kind: record.mediaKind)
                        .padding(6)
                        .fixedSize()
                        .zIndex(1)
                }
                .overlay(alignment: .topTrailing) {
                    if isSelectionMode {
                        VaultSelectionCheck(isSelected: isSelected)
                            .padding(6)
                            .zIndex(2)
                    }
                }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                restore(ids: [record.id])
            } label: {
                Label("取出到相册".localized, systemImage: "arrow.up.forward.app")
            }
            Button {
                export(ids: [record.id])
            } label: {
                Label("导出".localized, systemImage: "square.and.arrow.up")
            }
            Button {
                isSelectionMode = true
                selectedIDs.insert(record.id)
            } label: {
                Label("选择".localized, systemImage: "checkmark.circle")
            }
            Divider()
            Button(role: .destructive) {
                selectedIDs = [record.id]
                isSelectionMode = true
                isDeleteConfirmPresented = true
            } label: {
                Label("永久删除副本".localized, systemImage: "trash")
            }
        }
    }

    private var selectionToolbar: some View {
        HStack(spacing: Theme.Spacing.md) {
            Button("完成".localized) {
                finishSelection()
            }
            .buttonStyle(NeuTextButtonStyle(font: Theme.Typography.body.weight(.semibold)))

            Text("已选 %@ 件".localized(selectedIDs.count))
                .font(Theme.Typography.headline.monospacedDigit())
                .foregroundStyle(Theme.Text.primary)

            Spacer()

            Button {
                restore(ids: selectedIDs)
            } label: {
                Label("取出".localized, systemImage: "arrow.up.forward.app")
            }
            .buttonStyle(
                NeuPillButtonStyle(
                    horizontalPadding: Theme.Spacing.md
                )
            )

            Button {
                export(ids: Array(selectedIDs))
            } label: {
                Image(systemName: "square.and.arrow.up")
            }
            .buttonStyle(.neuIcon)
            .accessibilityLabel("导出".localized)

            Button {
                isDeleteConfirmPresented = true
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(NeuIconButtonStyle(tint: Theme.State.danger))
            .accessibilityLabel("永久删除".localized)
        }
        .padding(Theme.Spacing.md)
        .neuSurface(.raised, cornerRadius: Theme.Radius.dock)
        .padding(.horizontal, Theme.Spacing.page)
        .padding(.bottom, Theme.Spacing.md)
    }

    // MARK: - 动作

    private func toggleSelection(_ id: UUID) {
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
        } else {
            selectedIDs.insert(id)
        }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private func restore(ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        Task {
            let summary = await vault.restore(ids: Array(ids))
            finishSelection()
            if summary.restored > 0 {
                statistics.recordRestore(count: summary.restored)
            }

            if summary.failed == 0 {
                toastMessage = ToastMessage(
                    text: "已取出 %@ 件并放回相册".localized(summary.restored),
                    kind: .success
                )
            } else {
                toastMessage = ToastMessage(
                    text: "取出 %@ 件，失败 %@ 件（副本已保留）".localized(summary.restored, summary.failed),
                    kind: .warning
                )
            }
        }
    }

    private func export(ids: [UUID]) {
        guard !ids.isEmpty else { return }
        Task {
            let result = await vault.exportURLs(ids: ids)
            guard !result.urls.isEmpty else {
                toastMessage = ToastMessage(text: "没有可导出的文件".localized, kind: .warning)
                return
            }
            exportRequest = VaultExportRequest(
                urls: result.urls,
                temporaryDirectories: result.temporaryDirectories
            )
            exportTemporaryDirectories = result.temporaryDirectories
        }
    }

    private func cleanupExportTemporaries() {
        for directory in exportTemporaryDirectories {
            try? FileManager.default.removeItem(at: directory)
        }
        exportTemporaryDirectories.removeAll()
        exportRequest = nil
    }
}

// MARK: - 时间线数据

/// 时间线按日期分组：id 用当天零点，title 为本地化日期文案。
private struct VaultTimelineSection: Identifiable {
    let id: Date
    let title: String
    let records: [VaultRecord]
}

/// 时间线缩略图：一行一个，按图片实际宽高比铺满宽度（不裁剪成正方形）。
/// 用 L 档像素请求，避免复用网格小图放大发虚。
private struct VaultTimelineThumbnail: View {
    let record: VaultRecord
    @Environment(VaultStore.self) private var vault
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Theme.Surface.sunken

            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity)
                    .transition(.opacity)
            } else {
                Image(systemName: record.mediaKind == .video ? "video" : "photo")
                    .font(.system(size: 24, weight: .regular))
                    .foregroundStyle(Theme.Text.tertiary)
                    .frame(height: 140)
            }
        }
        .frame(maxWidth: .infinity)
        .task(id: record.id) {
            image = nil
            let id = record.id
            let maxPixel = max(900, UIScreen.main.bounds.width * UIScreen.main.scale)
            let thumbnail = await vault.thumbnailAsync(for: record, maxPixel: maxPixel)
            guard !Task.isCancelled, id == record.id else { return }
            image = thumbnail
        }
    }
}

/// 选择模式下的勾选圆框：未选空心、已选黄铜对勾，叠在缩略图右上角。
private struct VaultSelectionCheck: View {
    let isSelected: Bool

    var body: some View {
        ZStack {
            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Theme.Accent.brass)
            } else {
                Circle()
                    .fill(Color.black.opacity(0.45))
                Circle()
                    .strokeBorder(Color.white.opacity(0.9), lineWidth: 1.5)
            }
        }
        .font(.system(size: 22, weight: .semibold))
        .frame(width: 24, height: 24)
        .shadow(color: .black.opacity(0.3), radius: 2, x: 0, y: 1)
        .accessibilityHidden(true)
    }
}

// MARK: - 缩略图

struct VaultThumbnailView: View {
    let record: VaultRecord
    @Environment(VaultStore.self) private var vault
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Theme.Surface.sunken

            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity)
            } else {
                Image(systemName: record.mediaKind == .video ? "video" : "photo")
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(Theme.Text.tertiary)
            }
        }
        .clipped()
        .task(id: record.id) {
            image = nil
            let id = record.id
            let columnWidth = UIScreen.main.bounds.width / CGFloat(Theme.VaultGrid.columnCount)
            let maxPixel = max(320, columnWidth * UIScreen.main.scale)
            let thumbnail = await vault.thumbnailAsync(for: record, maxPixel: maxPixel)
            guard !Task.isCancelled, id == record.id else { return }
            image = thumbnail
        }
    }
}

/// 保险箱网格的类型角标：图片 / 实况 / 视频。
private struct VaultMediaBadge: View {
    let kind: MediaKind

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: symbolName)
                .font(.system(size: 11, weight: .bold))
            Text(title)
                .font(.system(size: 11, weight: .semibold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(Capsule().fill(Color.black.opacity(0.78)))
        .overlay {
            Capsule()
                .strokeBorder(Color.white.opacity(0.4), lineWidth: 0.5)
        }
        .fixedSize()
        .accessibilityLabel(kind.displayName)
    }

    private var symbolName: String {
        switch kind {
        case .video: "video.fill"
        case .livePhoto: "livephoto"
        default: "photo"
        }
    }

    private var title: String {
        switch kind {
        case .video: "视频".localized
        case .livePhoto: "实况".localized
        default: "图片".localized
        }
    }
}

// MARK: - 分隔线

/// 只画内部网格线：贴合单元格边界，不占布局空间、不产生间隙。
private struct VaultGridSeparators: View {
    let itemCount: Int

    var body: some View {
        GeometryReader { proxy in
            let side = proxy.size.width / CGFloat(Theme.VaultGrid.columnCount)
            let rows = max(1, Int(ceil(Double(itemCount) / Double(Theme.VaultGrid.columnCount))))
            let columns = Theme.VaultGrid.columnCount

            Canvas { context, _ in
                var path = Path()
                if columns > 1 {
                    for column in 1..<columns {
                        let x = side * CGFloat(column)
                        path.move(to: CGPoint(x: x, y: 0))
                        path.addLine(to: CGPoint(x: x, y: side * CGFloat(rows)))
                    }
                }
                if rows > 1 {
                    for row in 1..<rows {
                        let y = side * CGFloat(row)
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: proxy.size.width, y: y))
                    }
                }
                context.stroke(
                    path,
                    with: .color(Theme.VaultGrid.separator),
                    lineWidth: Theme.VaultGrid.lineWidth
                )
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - 分享

struct VaultExportRequest: Identifiable {
    let id = UUID()
    let urls: [URL]
    /// 导出旧版加密文件时产生的解密临时目录，分享结束后删除。
    let temporaryDirectories: [URL]
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
