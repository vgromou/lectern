import SwiftUI

/// The Settings window shared by the apps.
public struct LecternSettings: View {
    let family: DocumentFamily
    @AppStorage(Preferences.showRemoteImagesKey) private var showRemoteImages = false
    @AppStorage(Preferences.plantUMLConsentKey) private var plantUMLConsent = false
    @AppStorage(Preferences.plantUMLServerKey) private var plantUMLServer = "https://www.plantuml.com/plantuml"
    @AppStorage(Preferences.defaultDateModeKey) private var dateMode = DateDisplayMode.local.rawValue
    @AppStorage(Preferences.editorFontSizeKey) private var fontSize = Double(Preferences.defaultFontSize)

    public init(family: DocumentFamily) { self.family = family }

    public var body: some View {
        Form {
            DefaultAppSection(family: family)
            Section {
                Stepper(value: $fontSize, in: 9...28, step: 1) {
                    LabeledContent(String(localized: "Text Size"), value: "\(Int(fontSize)) pt")
                }
                if family != .markdown {
                    Picker(String(localized: "Times"), selection: $dateMode) {
                        Text(String(localized: "Local")).tag(DateDisplayMode.local.rawValue)
                        Text(String(localized: "Original")).tag(DateDisplayMode.original.rawValue)
                    }
                }
            }
            Section {
                Toggle(String(localized: "Load remote image previews"), isOn: $showRemoteImages)
            } footer: {
                Text(String(localized: "Off: nothing is sent over the network."))
                    .foregroundStyle(.secondary)
            }
            if family == .markdown {
                Section {
                    Toggle(String(localized: "Render PlantUML on a server"), isOn: $plantUMLConsent)
                    TextField(String(localized: "Server"), text: $plantUMLServer)
                        .disabled(!plantUMLConsent)
                } footer: {
                    Text(String(localized: "Diagram source is sent to this server. A local plantuml is used first when installed."))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }
}
