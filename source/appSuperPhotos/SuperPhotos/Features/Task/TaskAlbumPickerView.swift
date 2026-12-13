import SwiftUI

/// 任务取图范围。
enum AlbumPickerSelection {
    case all
    case uncategorized(UncategorizedKind)
    case album(AlbumItem)
}

/// 开始任务前选择相簿：待归类四类 + 我的所有相簿 + 全部照片。
struct TaskAlbumPickerView: View {
    @Environment(EntitlementStore.self) private var entitlements

    let allPhotoCount: Int
    /// nil 表示首次差集还没算完，行内显示「计算中…」。
    let uncategorizedCounts: UncategorizedKindCounts?
    let albums: [AlbumItem]
    let onSelect: (AlbumPickerSelection) -> Void
    let onClose: () -> Void

    @AppStorage(TaskPolicy.batchSizeKey) private var batchSize = TaskPolicy.batchSize

    private var batchLimit: Int {
        entitlements.isVIP
            ? TaskPolicy.clampedBatchSize(batchSize)
            : TaskPolicy.freeBatchSize
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: Theme.Spacing.sm) {
                    row(
                        title: "待归类".localized,
                        count: uncategorizedCounts?.all,
                        symbolName: "folder.badge.questionmark",
                        tint: Theme.Accent.brass
                    ) {
                        onSelect(.uncategorized(.all))
                    }

                    row(
                        title: "待归类照片".localized,
                        count: uncategorizedCounts?.photo,
                        symbolName: "photo",
                        tint: Theme.Text.secondary
                    ) {
                        onSelect(.uncategorized(.photo))
                    }

                    row(
                        title: "待归类视频".localized,
                        count: uncategorizedCounts?.video,
                        symbolName: "video",
                        tint: Theme.Text.secondary
                    ) {
                        onSelect(.uncategorized(.video))
                    }

                    row(
                        title: "待归类实况".localized,
                        count: uncategorizedCounts?.livePhoto,
                        symbolName: "livephoto",
                        tint: Theme.Text.secondary
                    ) {
                        onSelect(.uncategorized(.livePhoto))
                    }

                    if albums.isEmpty {
                        Text("还没有可整理的自建相簿".localized)
                            .font(Theme.Typography.caption)
                            .foregroundStyle(Theme.Text.tertiary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, Theme.Spacing.xl)
                    } else {
                        ForEach(albums) { album in
                            row(
                                title: album.title,
                                count: album.count,
                                symbolName: album.symbolName,
                                tint: Theme.Text.secondary
                            ) {
                                onSelect(.album(album))
                            }
                        }
                    }

                    row(
                        title: "全部照片".localized,
                        count: allPhotoCount,
                        symbolName: "photo.on.rectangle.angled",
                        tint: Theme.Text.secondary
                    ) {
                        onSelect(.all)
                    }
                }
                .padding(Theme.Spacing.page)

                Text(
                    entitlements.isVIP
                        ? "每批最多取 %@ 张（设置里可改）。相簿张数不足时按实际张数开始。".localized(batchLimit)
                        : "每批最多取 %@ 张（免费版固定）。相簿张数不足时按实际张数开始。".localized(batchLimit)
                )
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.Text.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Theme.Spacing.page)
                    .padding(.bottom, Theme.Spacing.page)
            }
            .background(Theme.Surface.base)
            .navigationTitle("选择相簿".localized)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("取消".localized, action: onClose)
                        .foregroundStyle(Theme.Text.secondary)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func row(
        title: String,
        count: Int?,
        symbolName: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: Theme.Spacing.md) {
                Image(systemName: symbolName)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 30, height: 30)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(Theme.Typography.body.weight(.semibold))
                        .foregroundStyle(Theme.Text.primary)
                        .lineLimit(1)

                    Text(count.map { "%@ 张".localized($0.formatted()) } ?? "计算中…".localized)
                        .font(Theme.Typography.caption.monospacedDigit())
                        .foregroundStyle(Theme.Text.secondary)
                }

                Spacer(minLength: Theme.Spacing.sm)

                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.Text.tertiary)
            }
            .padding(.horizontal, Theme.Spacing.md)
            .frame(minHeight: 58)
            .neuSurface(.raisedSmall, cornerRadius: Theme.Radius.card)
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(count.map { "%@，%@ 张".localized(title, $0) } ?? "%@，正在计算".localized(title))
    }
}

#Preview {
    TaskAlbumPickerView(
        allPhotoCount: 20318,
        uncategorizedCounts: UncategorizedKindCounts(all: 4210, photo: 3200, video: 810, livePhoto: 200),
        albums: [
            AlbumItem(id: "1", title: "旅行", kind: .user, count: 128, symbolName: "folder"),
            AlbumItem(id: "2", title: "家人", kind: .user, count: 64, symbolName: "folder")
        ],
        onSelect: { _ in },
        onClose: {}
    )
    .background(Theme.Surface.base)
}
