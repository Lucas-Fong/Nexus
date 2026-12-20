import Foundation

public enum CollectionConfigurationStatus: Equatable, Sendable {
    case unconfigured
    case configured
    case saved
    case invalidAPIURL
    case saveFailed
}

public struct CollectionConfigurationPresentation: Sendable {
    /// Only current, unsaved input is kept here. Stored endpoints are never copied back into it.
    public var apiURL = ""
    public var folder = ""
    /// `nil` means unconfigured; an empty string means the configured destination is the inbox.
    public private(set) var savedFolder: String?
    public private(set) var status: CollectionConfigurationStatus

    public init(store: any CollectionConfigurationStoring) {
        if let configuration = try? store.load() {
            folder = configuration.folder ?? ""
            savedFolder = folder
            status = .configured
        } else {
            status = .unconfigured
        }
    }

    public var canSave: Bool {
        CollectionURLValidator.endpoint(from: apiURL) != nil
    }

    public var statusMessage: String {
        switch status {
        case .unconfigured:
            "尚未配置收藏 API 链接。"
        case .configured:
            "已配置本机收藏 API；如需修改，请重新粘贴链接。"
        case .saved:
            "已保存到 Nexus 本机配置。"
        case .invalidAPIURL:
            "请输入有效的 HTTPS API 链接。"
        case .saveFailed:
            "无法保存本机配置，请检查应用权限后重试。"
        }
    }

    @discardableResult
    public mutating func save(to store: any CollectionConfigurationStoring) -> CollectionConfigurationStatus {
        guard CollectionURLValidator.endpoint(from: apiURL) != nil else {
            status = .invalidAPIURL
            return status
        }
        do {
            let configuration = CollectionConfiguration(apiURL: apiURL, folder: folder)
            try store.save(configuration)
            savedFolder = configuration.folder ?? ""
            apiURL = ""
            status = .saved
        } catch {
            status = .saveFailed
        }
        return status
    }

    @discardableResult
    public mutating func disconnect(using store: any CollectionConfigurationStoring) -> CollectionConfigurationStatus {
        do {
            try store.clear()
            apiURL = ""
            folder = ""
            savedFolder = nil
            status = .unconfigured
        } catch {
            status = .saveFailed
        }
        return status
    }
}
