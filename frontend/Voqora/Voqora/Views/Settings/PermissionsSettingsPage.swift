import SwiftUI

struct PermissionsSettingsSections: View {
    private var requiredKinds: [PermissionKind] {
        PermissionKind.allCases.filter(\.isRequired)
    }

    private var optionalKinds: [PermissionKind] {
        PermissionKind.allCases.filter { !$0.isRequired }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.section) {
            SettingsSection(
                title: "Needed for the basics",
                footer: "Without Accessibility, Voqora cannot read your selection or paste dictation. It copies to the clipboard instead."
            ) {
                ForEach(requiredKinds) { PermissionRow(kind: $0) }
            }
            SettingsSection(
                title: "Turn on as you need them",
                footer: "Screen Recording is only used when you read text from a screen region, and macOS asks the first time. Music ducking asks for Automation access separately, when it first runs."
            ) {
                ForEach(optionalKinds) { PermissionRow(kind: $0) }
            }
        }
    }
}
