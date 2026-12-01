import SwiftUI
import AppKit

@main
struct MidiAuditorApp: App {
    @State private var viewModel = AppViewModel()

    init() {
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        WindowGroup("MIDI Auditor — Hardware Controller Toolkit") {
            MainWindowView(vm: viewModel)
                .frame(minWidth: 1080, minHeight: 700)
                .onAppear {
                    NSApplication.shared.activate(ignoringOtherApps: true)
                }
        }
        .defaultSize(width: 1280, height: 820)
        .commands {
            CommandMenu("Studio") {
                Button("1. Raw Wire Monitor") {
                    viewModel.selectedSection = .rawMonitor
                }
                .keyboardShortcut("1", modifiers: .command)

                Button("2. Control Map & Audit") {
                    viewModel.selectedSection = .controllerMap
                }
                .keyboardShortcut("2", modifiers: .command)

                Button("3. LED & Output Probe") {
                    viewModel.selectedSection = .ledProbe
                }
                .keyboardShortcut("3", modifiers: .command)

                Button("4. Virtual MIDI Translator") {
                    viewModel.selectedSection = .virtualRemapper
                }
                .keyboardShortcut("4", modifiers: .command)

                Button("5. Hardware & USB X-Ray") {
                    viewModel.selectedSection = .hardwareBus
                }
                .keyboardShortcut("5", modifiers: .command)

                Divider()

                Button(viewModel.isLearningTranslatorInput ? "Stop Smart MIDI Learn" : "MIDI Learn + Smart Map") {
                    if viewModel.isLearningTranslatorInput {
                        viewModel.stopTranslatorLearn()
                    } else {
                        viewModel.startTranslatorLearn(forRuleID: nil)
                    }
                }
                .keyboardShortcut("l", modifiers: .command)

                Button(viewModel.showSimulatedDeck ? "Hide Simulated Hardware Deck" : "Show Simulated Hardware Deck") {
                    viewModel.showSimulatedDeck.toggle()
                }
                .keyboardShortcut("l", modifiers: [.command, .shift])

                Button("Ping Universal SysEx Identity") {
                    viewModel.sendRawHex("F0 7E 7F 06 01 F7")
                }
                .keyboardShortcut("i", modifiers: [.command, .shift])

                Button("All LEDs Off (Panic)") {
                    viewModel.sendAllLEDsOffPanic()
                }
                .keyboardShortcut(".", modifiers: .command)

                Divider()

                Button("Clear Packet Stream") {
                    viewModel.clearStream()
                }
                .keyboardShortcut("k", modifiers: .command)
            }

            CommandGroup(replacing: .saveItem) {
                Button("Save Controller Profile (.json)…") {
                    viewModel.saveJSONProfile()
                }
                .keyboardShortcut("s", modifiers: .command)

                Button("Load Controller Profile (.json)…") {
                    viewModel.loadJSONProfile()
                }
                .keyboardShortcut("o", modifiers: .command)

                Divider()

                Button("Export Markdown Audit & Map (.md)…") {
                    viewModel.exportMarkdownAudit()
                }
                .keyboardShortcut("e", modifiers: .command)

                Button("Export CSV Spreadsheet (.csv)…") {
                    viewModel.exportCSVMap()
                }
                .keyboardShortcut("e", modifiers: [.command, .shift])
            }
        }
    }
}
