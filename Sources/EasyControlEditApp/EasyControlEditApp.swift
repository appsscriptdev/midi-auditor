import SwiftUI
import AppKit
import EasyControlCore

@main
struct EasyControlEditApp: App {
    @State private var viewModel = EditorViewModel()

    init() {
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        WindowGroup("Easy Control Edit — WORLDE EasyControl.9 Studio") {
            EasyControlMainWindow(vm: viewModel)
                .frame(minWidth: 1120, minHeight: 650)
                .preferredColorScheme(.dark)
                .onAppear {
                    NSApplication.shared.activate(ignoringOtherApps: true)
                }
        }
        .defaultSize(width: 1260, height: 720)
        .commands {
            CommandGroup(replacing: .saveItem) {
                Button("Load Preset (.json / .bin / .plist)…") {
                    viewModel.loadPresetFile()
                }
                .keyboardShortcut("o", modifiers: .command)
                .disabled(viewModel.isBusy)

                Button("Save 4-Scene Preset (.json)…") {
                    viewModel.savePresetJSON()
                }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(viewModel.isBusy)

                Button("Export Raw 888-Byte EEPROM (.bin)…") {
                    viewModel.exportRawEEPROMBinary()
                }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(viewModel.isBusy)
            }

            CommandMenu("Hardware") {
                Button("Read All 4 Scenes from Controller") {
                    Task { await viewModel.readFromHardware() }
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(viewModel.isBusy || !viewModel.isControllerReady)

                Button("Write All 4 Scenes to Controller") {
                    Task { await viewModel.writeToHardware() }
                }
                .keyboardShortcut("w", modifiers: [.command, .shift])
                .disabled(viewModel.isBusy || !viewModel.isControllerReady)

                Button("Test Handshake") {
                    Task { await viewModel.verifyConnection() }
                }
                .keyboardShortcut("t", modifiers: [.command, .shift])
                .disabled(viewModel.isBusy || !viewModel.isControllerReady)

                Divider()

                Button("Rescan MIDI & USB Ports") {
                    viewModel.refreshEndpoints()
                }
                .disabled(viewModel.isBusy)

                Divider()

                Button("Protocol & Reverse-Engineering Notes…") {
                    viewModel.showProtocolSheet = true
                }
                .keyboardShortcut("i", modifiers: .command)
            }

            CommandMenu("Scenes") {
                ForEach(0..<EasyControlConstants.sceneCount, id: \.self) { idx in
                    Button("Select Scene \(idx + 1)") {
                        viewModel.selectedSceneIndex = idx
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(idx + 1)")), modifiers: .command)
                }

                Divider()

                Button("Copy Current Scene") {
                    viewModel.copyCurrentScene()
                }
                Button("Paste into Current Scene") {
                    viewModel.pasteToCurrentScene()
                }
                .disabled(viewModel.clipboardScene == nil)

                Button("Duplicate Current Scene to All 4 Banks") {
                    viewModel.duplicateCurrentSceneToAllBanks()
                }

                Divider()

                Button("Reset Current Scene to Factory Defaults") {
                    viewModel.resetCurrentSceneToFactory()
                }
                Button("Reset All 4 Scenes to Factory Defaults") {
                    viewModel.resetAllScenesToFactory()
                }
            }
        }
    }
}

struct EasyControlMainWindow: View {
    @Bindable var vm: EditorViewModel

    var body: some View {
        VStack(spacing: 0) {
            TopHardwareToolbarView(vm: vm)

            HSplitView {
                // Left/Center Interactive EasyControl.9 Surface
                ScrollView([.horizontal, .vertical]) {
                    EasyControlDeckSurfaceView(vm: vm)
                        .frame(minWidth: 800)
                        .padding(16)
                }
                .frame(minWidth: 760, maxWidth: .infinity, maxHeight: .infinity)
                .background(EasyTheme.windowBG)

                // Right Parameter Inspector
                ControlInspectorPanelView(vm: vm)
                    .frame(minWidth: 310, idealWidth: 335, maxWidth: 380, maxHeight: .infinity)
            }

            Divider()

            BottomLiveMonitorBarView(vm: vm)
        }
        .background(EasyTheme.windowBG)
        .sheet(isPresented: $vm.showProtocolSheet) {
            ProtocolReferenceSheet()
        }
    }
}
