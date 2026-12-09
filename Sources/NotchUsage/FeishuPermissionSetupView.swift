import AppKit
import SwiftUI
import NotchUsageCore

struct FeishuPermissionSetupView: View {
    let appID: String

    @State private var permissions = FeishuSetupPermissions()
    @State private var copyStatus = ""

    var body: some View {
        GroupBox("一次性开通权限") {
            VStack(alignment: .leading, spacing: 9) {
                Text("1. 批量开通应用身份权限")
                    .font(.subheadline.weight(.semibold))
                Text("先为自建应用添加「机器人」能力，再勾选要用的功能并复制权限配置。")
                    .foregroundStyle(.secondary)

                Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 6) {
                    GridRow {
                        Toggle("网页收藏和笔记（含字段模板）", isOn: $permissions.bitable)
                        Toggle("使用知识库链接", isOn: $permissions.wikiLinks)
                            .disabled(!permissions.bitable)
                    }
                    GridRow {
                        Toggle("从云空间选择目标", isOn: $permissions.drivePicker)
                        Toggle("会议纪要", isOn: $permissions.meetingMinutes)
                    }
                }
                .toggleStyle(.checkbox)
                .onChange(of: permissions) { _ in copyStatus = "" }

                if !permissions.tenantScopes.isEmpty {
                    Text(permissions.tenantScopes.joined(separator: " · "))
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                HStack(spacing: 10) {
                    Button("复制权限配置", action: copyPermissions)
                        .disabled(permissions.tenantScopes.isEmpty)
                    Link(permissionsURL == nil ? "打开飞书开放平台" : "打开应用权限管理",
                         destination: permissionsURL ?? URL(string: "https://open.feishu.cn/app")!)
                    if !copyStatus.isEmpty { Text(copyStatus).foregroundStyle(.secondary) }
                }
                Text("在开放平台进入「权限管理 → 批量导入/导出权限 → 导入」，粘贴后确认新增权限。接着在「版本管理与发布」发布新版本，如需审核，等管理员通过后继续。")
                    .foregroundStyle(.secondary)

                if permissions.bitable || permissions.meetingMinutes {
                    Divider()

                    Text("2. 给同一个应用授权目标资源")
                        .font(.subheadline.weight(.semibold))
                    VStack(alignment: .leading, spacing: 5) {
                        if permissions.bitable {
                            Text("在网页收藏和笔记的目标多维表格中，请所有者从右上角「··· → 更多 → 添加文档应用」添加该应用，授予「可编辑」，以便写入记录和套用模板。")
                            if permissions.wikiLinks {
                                Text("使用知识库链接时，请知识库管理员同时授予该应用目标节点的阅读权限。")
                            }
                        }
                        if permissions.meetingMinutes {
                            Text("会议纪要请选择由当前应用创建的云空间文件夹。飞书以应用身份创建文档时，对目标文件夹有这个要求。")
                        }
                        Link("查看飞书资源授权图解", destination: URL(string: "https://www.feishu.cn/content/383321056779")!)
                    }
                    .foregroundStyle(.secondary)
                }
            }
            .font(.caption)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
    }

    private var permissionsURL: URL? {
        let identifier = appID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard identifier.range(of: #"^cli_[A-Za-z0-9]+$"#, options: .regularExpression) != nil else {
            return nil
        }
        return URL(string: "https://open.feishu.cn/app/\(identifier)/auth")
    }

    private func copyPermissions() {
        guard let json = try? permissions.importJSON() else {
            copyStatus = "生成权限配置失败"
            return
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        copyStatus = pasteboard.setString(json, forType: .string) ? "已复制" : "复制失败"
    }
}
