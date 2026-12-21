import NotchUsageCore
import SwiftUI

struct WorkspaceAppearanceSettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Binding var preferences: PopupWorkspacePreferences
    @State private var editingSizes = false
    @FocusState private var focusedPalette: WorkspacePalette?

    private var fontSummary: String {
        let applications = WorkspaceFontApplication.allCases
        return WorkspaceFontSize.allCases.compactMap { size in
            let count = applications.filter { preferences.fontSize(for: $0) == size }.count
            return count == 0 ? nil : "\(size.title) \(count) 项"
        }.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingsPrimaryControl(title: "明暗模式", detail: colorScheme == .dark ? "当前使用深色" : "当前使用浅色") {
                Picker("明暗模式", selection: $preferences.appearance) {
                    Text("跟随电脑").tag(WorkspaceAppearance.system)
                    Text("深色").tag(WorkspaceAppearance.dark)
                    Text("浅色").tag(WorkspaceAppearance.light)
                }
                .labelsHidden().pickerStyle(.segmented)
            }

            SettingsListGroup(title: "配色") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 10)], spacing: 10) {
                    ForEach(WorkspacePalette.allCases, id: \.self) { palette in
                        paletteButton(palette)
                    }
                }
                .padding(14)
            }

            SettingsListGroup(title: "文字大小") {
                SettingsDetailRow(symbol: "textformat.size", title: "工作台字号",
                                  detail: fontSummary, status: "按应用调整") {
                    editingSizes = true
                }
            }
        }
        .sheet(isPresented: $editingSizes) {
            SettingsDetailSheet(title: "工作台字号") {
                FontSizeList(preferences: $preferences)
            }
        }
    }

    private func paletteButton(_ palette: WorkspacePalette) -> some View {
        let colors = palette.colors(for: colorScheme)
        let accent = colors?.accent ?? .accentColor
        let isSelected = palette == preferences.palette
        let shape = RoundedRectangle(cornerRadius: 8)
        return Button {
            if !isSelected { preferences.palette = palette }
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Circle()
                        .fill(accent)
                        .frame(width: 12, height: 12)
                    Spacer(minLength: 4)
                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(accent)
                    }
                }
                .frame(height: 14)
                Text(palette.title)
                    .font(.callout.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(.primary)
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(colors?.sidebar ?? Color(nsColor: .controlBackgroundColor), in: shape)
            .overlay {
                shape.strokeBorder(isSelected ? accent : Color.primary.opacity(0.15), lineWidth: isSelected ? 1.5 : 1)
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .focused($focusedPalette, equals: palette)
        .overlay {
            if focusedPalette == palette {
                RoundedRectangle(cornerRadius: 11)
                    .strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 2)
                    .padding(-3)
                    .allowsHitTesting(false)
            }
        }
        .accessibilityLabel(palette.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("nexus-palette-\(palette.rawValue)")
    }
}

private struct FontSizeList: View {
    @Binding var preferences: PopupWorkspacePreferences
    @State private var search = ""
    private let rowHeight: CGFloat = 40

    private func title(for application: WorkspaceFontApplication) -> String {
        let name = application.settingsSection.rawValue
        return application == .cubox ? "\(name) 收藏状态" : name
    }

    private var applications: [WorkspaceFontApplication] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return WorkspaceFontApplication.allCases.filter {
            query.isEmpty || title(for: $0).localizedStandardContains(query)
        }
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("搜索应用", text: $search).textFieldStyle(.plain)
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("清空搜索")
                }
            }
            .padding(8)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(applications) { application in
                        HStack(spacing: 8) {
                            WorkspaceApplicationIconView(icon: application.settingsSection.sidebarIcon)
                            Text(title(for: application)).lineLimit(1)
                            Spacer(minLength: 4)
                            Picker("\(title(for: application)) 字号", selection: Binding(
                                get: { preferences.fontSize(for: application) },
                                set: { preferences.setFontSize($0, for: application) }
                            )) {
                                ForEach(WorkspaceFontSize.allCases, id: \.self) { size in
                                    Text(size.title).tag(size)
                                }
                            }
                            .labelsHidden().pickerStyle(.segmented).frame(width: 192)
                            .accessibilityIdentifier("nexus-font-size-\(application.rawValue)")
                        }
                        .frame(height: rowHeight)
                        .padding(.horizontal, 10)
                    }
                }
            }
            .frame(height: 7 * rowHeight)
            .overlay {
                if applications.isEmpty {
                    Text("未找到匹配的应用").foregroundStyle(.secondary)
                }
            }
            .background(.background, in: RoundedRectangle(cornerRadius: 10))
        }
    }
}
