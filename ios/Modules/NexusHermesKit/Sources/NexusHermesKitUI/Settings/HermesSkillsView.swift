#if canImport(SwiftUI)
import SwiftUI
import NexusHermesKit

public struct HermesSkillsView: View {
    @ObservedObject var caps: HermesCapabilitiesModel
    @State private var searchText = ""

    public init(caps: HermesCapabilitiesModel) {
        self.caps = caps
    }

    private var filtered: [SkillInfo] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return caps.skills }
        return caps.skills.filter {
            $0.name.localizedCaseInsensitiveContains(query)
                || $0.description.localizedCaseInsensitiveContains(query)
                || $0.category.localizedCaseInsensitiveContains(query)
        }
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: HermesSpace.sm) {
                searchField
                if !caps.isConfigured {
                    HermesEmptyState(
                        L10n.string("servers.needConnection"),
                        systemImage: "sparkles.rectangle.stack",
                        description: L10n.string("servers.connect.description"),
                        actionTitle: L10n.string("servers.connectAction"),
                        action: { HermesWorkspaceModel.shared.showConnectionSheet = true }
                    )
                } else if caps.isLoadingSkills && caps.skills.isEmpty {
                    HermesLoadingRow(L10n.string("skills.loading"))
                } else if let error = caps.errorMessage {
                    HermesErrorBanner(error) {
                        Task { await caps.loadSkills() }
                    }
                } else if filtered.isEmpty {
                    HermesEmptyState(
                        L10n.string("skills.empty"),
                        systemImage: "sparkles.rectangle.stack",
                        description: L10n.string("skills.note")
                    )
                } else {
                    ForEach(filtered) { skill in
                        skillRow(skill)
                    }
                }
            }
            .padding(HermesSpace.md)
        }
        .background(HermesPalette.background.ignoresSafeArea())
        .navigationTitle(Text(L10n.string("settings.skills")))
        .task { await caps.loadSkills() }
        .refreshable { await caps.loadSkills() }
    }

    private var searchField: some View {
        HStack(spacing: HermesSpace.xs) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(HermesPalette.textTertiary)
            TextField("", text: $searchText)
                .textFieldStyle(.plain)
                .accessibilityLabel(Text(L10n.string("skills.search")))
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(HermesPalette.textTertiary)
                }
                .buttonStyle(.borderless)
            }
        }
        .overlay(alignment: .leading) {
            if searchText.isEmpty {
                Text(L10n.string("skills.search"))
                    .font(HermesFont.footnote)
                    .foregroundStyle(HermesPalette.textTertiary)
                    .padding(.leading, 22)
                    .allowsHitTesting(false)
            }
        }
        .padding(.horizontal, HermesSpace.sm)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: HermesRadius.md, style: .continuous).fill(HermesPalette.surface))
    }

    private func skillRow(_ skill: SkillInfo) -> some View {
        VStack(alignment: .leading, spacing: HermesSpace.xs) {
            HStack(alignment: .firstTextBaseline, spacing: HermesSpace.sm) {
                Text(verbatim: skill.name)
                    .font(HermesFont.headline)
                    .foregroundStyle(HermesPalette.textPrimary)
                if skill.enabled {
                    HermesStatusPill(L10n.string("skills.enabled"), tone: .success)
                } else {
                    HermesStatusPill(L10n.string("skills.disabled"), tone: .neutral)
                }
                if skill.locked == true {
                    HermesStatusPill(L10n.string("skills.locked"), tone: .warning)
                }
                if let revoked = skill.revoked, !revoked.isEmpty {
                    HermesStatusPill(L10n.string("skills.revoked"), tone: .danger)
                }
                Spacer(minLength: 0)
            }
            if !skill.description.isEmpty {
                Text(skill.description)
                    .font(HermesFont.footnote)
                    .foregroundStyle(HermesPalette.textSecondary)
            }
            HStack(spacing: HermesSpace.xs) {
                if !skill.category.isEmpty {
                    Text(skill.category)
                        .font(HermesFont.caption2)
                        .foregroundStyle(HermesPalette.textTertiary)
                }
                if let provenance = skill.provenance, !provenance.isEmpty {
                    Text(provenance)
                        .font(HermesFont.caption2)
                        .foregroundStyle(HermesPalette.textTertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: HermesSpace.sm) {
                Button {
                    Task { await caps.setSkillEnabled(skill, enabled: !skill.enabled) }
                } label: {
                    Text(L10n.string(skill.enabled ? "skills.disable" : "skills.enable"))
                        .font(HermesFont.caption)
                }
                .buttonStyle(.bordered)
                .disabled(caps.busySkills.contains(skill.name) || !skill.revoked.isNilOrEmpty)
                Button {
                    Task { await caps.setSkillLocked(skill, locked: !(skill.locked ?? false)) }
                } label: {
                    Text(L10n.string((skill.locked ?? false) ? "skills.unlock" : "skills.lock"))
                        .font(HermesFont.caption)
                }
                .buttonStyle(.bordered)
                .disabled(caps.busySkills.contains(skill.name))
                Spacer(minLength: 0)
                NavigationLink {
                    HermesSkillContentView(caps: caps, skill: skill)
                } label: {
                    Text(L10n.string("skills.view"))
                        .font(HermesFont.caption)
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(HermesSpace.md)
        .background(RoundedRectangle(cornerRadius: HermesRadius.lg, style: .continuous).fill(HermesPalette.surface))
    }
}

private extension Optional where Wrapped == String {
    var isNilOrEmpty: Bool { self?.isEmpty != false }
}

public struct HermesSkillContentView: View {
    @ObservedObject var caps: HermesCapabilitiesModel
    let skill: SkillInfo

    public init(caps: HermesCapabilitiesModel, skill: SkillInfo) {
        self.caps = caps
        self.skill = skill
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: HermesSpace.md) {
                HermesInlineMessage(L10n.string("skills.readOnly"))
                if caps.isLoadingSkillContent {
                    HermesLoadingRow(L10n.string("skills.content.loading"))
                } else if let error = caps.skillContentError {
                    HermesErrorBanner(error) {
                        Task { await caps.loadSkillContent(skill) }
                    }
                } else if let content = caps.skillContent {
                    Text(verbatim: content.content)
                        .font(HermesFont.monoSmall)
                        .foregroundStyle(HermesPalette.textPrimary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(HermesSpace.md)
                        .background(RoundedRectangle(cornerRadius: HermesRadius.md, style: .continuous).fill(HermesPalette.surface))
                } else {
                    HermesEmptyState(
                        L10n.string("skills.empty"),
                        systemImage: "doc.text",
                        description: L10n.string("skills.content")
                    )
                }
            }
            .padding(HermesSpace.md)
        }
        .background(HermesPalette.background.ignoresSafeArea())
        .navigationTitle(Text(verbatim: skill.name))
        .task { await caps.loadSkillContent(skill) }
    }
}
#endif
