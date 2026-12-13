import Foundation
import Photos

enum VaultRestoreError: LocalizedError {
    case missingFile
    case writeFailed(String)
    case assetMissing

    var errorDescription: String? {
        switch self {
        case .missingFile:
            return "保险箱文件缺失，无法取出".localized
        case .writeFailed(let detail):
            return "重建资产失败：%@".localized(detail)
        case .assetMissing:
            return "重建后的资产找不到".localized
        }
    }
}

/// 取出：原件已在入库时删除，因此一律用 `PHAssetCreationRequest` 重建。
enum VaultRestorer {
    /// 交给后台 PhotoKit 变更闭包的纯值（全部 Sendable，不捕获 @Model / @Observable 对象）。
    private struct RestorePayload: Sendable {
        let primaryURL: URL
        let pairedURL: URL?
        let capturedAt: Date?
        let fileName: String
        let isVideo: Bool
    }

    static func restore(_ record: VaultRecord, media: VaultPreparedMedia) async throws {
        let primaryURL = media.imageURL
        guard FileManager.default.fileExists(atPath: primaryURL.path) else {
            throw VaultRestoreError.missingFile
        }

        // 在 main actor 侧把非 Sendable 的 record/media 摊平成纯值，再交给后台闭包。
        let payload = RestorePayload(
            primaryURL: primaryURL,
            pairedURL: media.videoURL,
            capturedAt: record.capturedAt,
            fileName: record.fileName,
            isVideo: record.mediaKind == .video
        )
        let albumNames = record.albumNames

        let createdLocalID: String?
        do {
            createdLocalID = try await createAsset(payload: payload)
        } catch {
            throw VaultRestoreError.writeFailed(error.localizedDescription)
        }

        guard let createdLocalID else { throw VaultRestoreError.assetMissing }
        await addToAlbumsIfPossible(localID: createdLocalID, titles: albumNames)
    }

    /// performChanges 的闭包由 PhotoKit 在 com.apple.PHPhotoLibrary.changes 队列执行，
    /// 必须 nonisolated，否则 Swift 6 默认 MainActor 隔离会在闭包里插入 executor 检查而崩溃。
    private nonisolated static func createAsset(payload: RestorePayload) async throws -> String? {
        var createdLocalID: String?
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.creationDate = payload.capturedAt

            let options = PHAssetResourceCreationOptions()
            options.originalFilename = payload.fileName

            if payload.isVideo {
                request.addResource(with: .video, fileURL: payload.primaryURL, options: options)
            } else {
                request.addResource(with: .photo, fileURL: payload.primaryURL, options: options)

                if let pairedURL = payload.pairedURL,
                   FileManager.default.fileExists(atPath: pairedURL.path) {
                    let pairedOptions = PHAssetResourceCreationOptions()
                    pairedOptions.originalFilename = pairedFileName(for: payload.fileName)
                    request.addResource(with: .pairedVideo, fileURL: pairedURL, options: pairedOptions)
                }
            }

            createdLocalID = request.placeholderForCreatedAsset?.localIdentifier
        }
        return createdLocalID
    }

    // MARK: - 相簿回填

    private static func addToAlbumsIfPossible(localID: String, titles: [String]) async {
        guard !titles.isEmpty else { return }
        let collections = matchingAlbums(titles: titles)
        guard !collections.isEmpty else { return }
        await add(localID: localID, to: collections)
    }

    /// 同样在后台队列执行 performChanges，恢复成 nonisolated。
    private nonisolated static func add(localID: String, to collections: [PHAssetCollection]) async {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [localID], options: nil).firstObject else {
            return
        }
        try? await PHPhotoLibrary.shared().performChanges {
            for collection in collections {
                PHAssetCollectionChangeRequest(for: collection)?.addAssets([asset] as NSArray)
            }
        }
    }

    private nonisolated static func matchingAlbums(titles: [String]) -> [PHAssetCollection] {
        let fetched = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil)
        var result: [PHAssetCollection] = []
        fetched.enumerateObjects { collection, _, _ in
            guard let title = collection.localizedTitle, titles.contains(title) else { return }
            result.append(collection)
        }
        return result
    }

    private nonisolated static func pairedFileName(for fileName: String) -> String {
        let base = (fileName as NSString).deletingPathExtension
        return base + ".mov"
    }
}
