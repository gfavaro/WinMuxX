import SwiftUI

struct SettingsLayoutSpacingSection: View {
    var model: ShortcutSettingsModel
    @Environment(\.settingsSearchTarget) private var searchTarget
    @State private var showsDetails = false
    @SettingsDraft("gaps.inner.horizontal", load: { settingsConstantValue(config.gaps.inner.horizontal) }) private var innerHorizontalGap: Int
    @SettingsDraft("gaps.inner.vertical", load: { settingsConstantValue(config.gaps.inner.vertical) }) private var innerVerticalGap: Int
    @SettingsDraft("gaps.outer.left", load: { settingsConstantValue(config.gaps.outer.left) }) private var outerLeftGap: Int
    @SettingsDraft("gaps.outer.right", load: { settingsConstantValue(config.gaps.outer.right) }) private var outerRightGap: Int
    @SettingsDraft("gaps.outer.top", load: { settingsConstantValue(config.gaps.outer.top) }) private var outerTopGap: Int
    @SettingsDraft("gaps.outer.bottom", load: { settingsConstantValue(config.gaps.outer.bottom) }) private var outerBottomGap: Int

    var body: some View {
        SettingsSection("Window spacing") {
            if hasPerMonitorGaps {
                Text("These values edit the default spacing. Per-display overrides in your config are preserved.")
                .font(.callout).foregroundStyle(.secondary)
            }
            SettingsGapPreview(values: SettingsGapPreviewValues(horizontal: innerHorizontalGap, vertical: innerVerticalGap,
                left: outerLeftGap, right: outerRightGap, top: outerTopGap, bottom: outerBottomGap))
            Picker("Window gaps", selection: Binding(get: { uniformGap }, set: { setUniformGap($0) })) {
                if uniformGap == -1 { Text("Custom").tag(-1) }
                ForEach([0, 4, 8, 12, 16, 24], id: \.self) { gap in
                    Text(gap == 0 ? "None" : "\(gap) pt").tag(gap)
                }
            }
            DisclosureGroup("Customize gaps", isExpanded: $showsDetails) {
                SettingsGapSlider(model: model, id: "gaps.inner.horizontal", title: "Horizontal", value: $innerHorizontalGap, range: 0...80,
                    help: "Space between windows side by side.", savedValue: settingsConstantValue(config.gaps.inner.horizontal)) {
                    persist("gaps", "inner.horizontal", settingsGapValue(config.gaps.inner.horizontal, replacingDefaultWith: innerHorizontalGap))
                }
                SettingsGapSlider(model: model, id: "gaps.inner.vertical", title: "Vertical", value: $innerVerticalGap, range: 0...80,
                    help: "Space between vertically stacked windows.", savedValue: settingsConstantValue(config.gaps.inner.vertical)) {
                    persist("gaps", "inner.vertical", settingsGapValue(config.gaps.inner.vertical, replacingDefaultWith: innerVerticalGap))
                }
                Divider()
                SettingsGapSlider(model: model, id: "gaps.outer.left", title: "Left", value: $outerLeftGap, range: 0...120,
                    help: "Space from the sidebar or the left display edge.", savedValue: settingsConstantValue(config.gaps.outer.left)) {
                    persist("gaps", "outer.left", settingsGapValue(config.gaps.outer.left, replacingDefaultWith: outerLeftGap))
                }
                SettingsGapSlider(model: model, id: "gaps.outer.right", title: "Right", value: $outerRightGap, range: 0...120,
                    help: "Space from the right display edge.", savedValue: settingsConstantValue(config.gaps.outer.right)) {
                    persist("gaps", "outer.right", settingsGapValue(config.gaps.outer.right, replacingDefaultWith: outerRightGap))
                }
                SettingsGapSlider(model: model, id: "gaps.outer.top", title: "Top", value: $outerTopGap, range: 0...120,
                    help: "Space from the top of the usable display area.", savedValue: settingsConstantValue(config.gaps.outer.top)) {
                    persist("gaps", "outer.top", settingsGapValue(config.gaps.outer.top, replacingDefaultWith: outerTopGap))
                }
                SettingsGapSlider(model: model, id: "gaps.outer.bottom", title: "Bottom", value: $outerBottomGap, range: 0...120,
                    help: "Space from the bottom display edge.", savedValue: settingsConstantValue(config.gaps.outer.bottom)) {
                    persist("gaps", "outer.bottom", settingsGapValue(config.gaps.outer.bottom, replacingDefaultWith: outerBottomGap))
                }
            }
        }
        .onChange(of: searchTarget, initial: true) {
            if searchTarget?.id.hasPrefix("gaps.") == true { showsDetails = true }
        }
    }

    private var uniformGap: Int {
        let values = [innerHorizontalGap, innerVerticalGap, outerLeftGap, outerRightGap, outerTopGap, outerBottomGap]
        return values.allSatisfy { $0 == innerHorizontalGap } && [0, 4, 8, 12, 16, 24].contains(innerHorizontalGap)
            ? innerHorizontalGap : -1
    }

    private func setUniformGap(_ gap: Int) {
        guard gap >= 0 else { return }
        innerHorizontalGap = gap
        innerVerticalGap = gap
        outerLeftGap = gap
        outerRightGap = gap
        outerTopGap = gap
        outerBottomGap = gap
        let edits: [SettingsConfigEdit] = [
            .init(section: "gaps", key: "inner.horizontal", renderedValue: settingsGapValue(config.gaps.inner.horizontal, replacingDefaultWith: gap)),
            .init(section: "gaps", key: "inner.vertical", renderedValue: settingsGapValue(config.gaps.inner.vertical, replacingDefaultWith: gap)),
            .init(section: "gaps", key: "outer.left", renderedValue: settingsGapValue(config.gaps.outer.left, replacingDefaultWith: gap)),
            .init(section: "gaps", key: "outer.right", renderedValue: settingsGapValue(config.gaps.outer.right, replacingDefaultWith: gap)),
            .init(section: "gaps", key: "outer.top", renderedValue: settingsGapValue(config.gaps.outer.top, replacingDefaultWith: gap)),
            .init(section: "gaps", key: "outer.bottom", renderedValue: settingsGapValue(config.gaps.outer.bottom, replacingDefaultWith: gap)),
        ]
        persistSettingsConfigEdits(edits, model: model, draftIDs: Set(edits.map { "gaps.\($0.key)" }))
    }

    private var hasPerMonitorGaps: Bool {
        [config.gaps.inner.horizontal, config.gaps.inner.vertical, config.gaps.outer.left,
        config.gaps.outer.right, config.gaps.outer.top, config.gaps.outer.bottom].contains {
            if case .perMonitor = $0 { return true }
            return false
        }
    }

    private func persist(_ section: String?, _ key: String, _ value: String) {
        persistSettingsConfig(section: section, key: key, renderedValue: value, model: model)
    }
}

private func settingsConstantValue(_ value: DynamicConfigValue<Int>) -> Int {
    switch value {
        case .constant(let value): value
        case .perMonitor(_, let `default`): `default`
    }
}
