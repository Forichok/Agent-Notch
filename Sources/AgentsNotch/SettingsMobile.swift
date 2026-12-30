import AppKit
import NotchCore
import SwiftUI

struct SettingsMobile: View {
    @ObservedObject private var model = MobileSharing.shared
    @State private var configure = false

    var body: some View {
        Section {
            HStack(spacing: 10) {
                Image(systemName: "ipad.and.iphone")
                    .font(.title2).foregroundStyle(Color.accentColor).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(Loc.t("iPhone & iPad", "iPhone и iPad")).fontWeight(.medium)
                    Text(model.active
                         ? Loc.t("Read-only access is on", "Включён доступ для чтения")
                         : Loc.t("Mobile access is off", "Доступ с устройств выключен"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(Loc.t("Set Up…", "Настроить…")) { configure = true }
            }.padding(.vertical, 3)
        }
        .onAppear { model.checkStatus() }
        .sheet(isPresented: $configure) { MobileConfiguration(model: model) }
    }
}

struct MobileConfiguration: View {
    @ObservedObject var model: MobileSharing
    var preview = false
    @Environment(\.dismiss) private var dismiss
    @State private var label = "iPhone"
    @State private var removing: MobilePairedDevice?
    @State private var showChoice = false
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label(Loc.t("iPhone & iPad", "iPhone и iPad"), systemImage: "ipad.and.iphone")
                    .font(.title3.bold())
                Spacer()
                Button(Loc.t("Done", "Готово")) { dismiss() }.keyboardShortcut(.defaultAction)
                    .disabled(model.committing)
            }
            .padding(.horizontal, 22).padding(.vertical, 16)
            Divider()
            if let scope = model.picker {
                MobileTransferPicker(model: model, scope: scope).id(scope.id)
            } else {
                options
            }
        }
        .frame(width: 496, height: 502)
        .interactiveDismissDisabled(model.committing)
        .onAppear { if !preview { model.loadSettings() } }
        .onDisappear { model.closeSettings() }
        .onReceive(tick) { _ in model.checkStatus() }
        .confirmationDialog(Loc.t("Revoke this device?", "Отозвать доступ?"), isPresented: $showChoice,
                            presenting: removing) { device in
            Button(Loc.t("Revoke", "Отозвать"), role: .destructive) { model.remove(device) }
            Button(SettingsText.cancel, role: .cancel) {}
        } message: { device in
            Text(Loc.t("The next request from \(device.label) will be rejected. An offline snapshot may remain until then.",
                       "Следующий запрос от «\(device.label)» будет отклонён. До этого снимок может остаться на устройстве."))
        }
    }

    private var options: some View {
        Form {
            if !model.active {
                Section {
                    HStack {
                        Label(Loc.t("One-time snapshot", "Разовый снимок"), systemImage: "square.and.arrow.up")
                        Spacer()
                        Button(Loc.t("Choose a device…", "Выбрать устройство…")) { model.chooseDevice() }
                            .disabled(model.finding || model.busy)
                    }
                } footer: {
                    Text(Loc.t("Send once via Xcode. Requires a personal build on the device. Network sharing stays off.",
                               "Через Xcode, без включения доступа по сети. На устройстве нужна личная сборка Agent Notch."))
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Section {
                Toggle(Loc.t("Share agent status", "Доступ к сводке агентов"), isOn: Binding(
                    get: { model.active },
                    set: { on in if on { Task { await model.start() } } else { model.stop() } }
                ))
                .toggleStyle(.switch)
                .disabled(model.busy || (!model.active && model.address.isEmpty))
                if model.networks.isEmpty {
                    HStack {
                        Text(Loc.t("No private network found.", "Частная сеть не найдена."))
                        Spacer()
                        Button(Loc.t("Check again", "Проверить ещё раз")) { model.loadSettings() }
                    }
                } else {
                    Picker(Loc.t("Private address", "Адрес в частной сети"), selection: $model.address) {
                        ForEach(model.networks, id: \.address) { interface in
                            Text(interface.name + "  ·  " + interface.address).tag(interface.address)
                        }
                    }
                    .disabled(model.active || model.busy)
                }
            } footer: {
                Text(Loc.t("Until you quit. Paired devices see projects, short titles and status, including when screen privacy is on. They can’t answer requests or read chats.",
                           "До выхода из приложения. На устройствах видны проект, короткое название задачи и статус, даже при защите экрана Mac. Читать переписку и отвечать агентам нельзя."))
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let issue = model.issue {
                Section {
                    Label(issue, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
            }
            if model.active {
                Section(Loc.t("Pair a device", "Подключить устройство")) {
                    TextField(Loc.t("Device name", "Имя устройства"), text: $label)
                        .disabled(model.invitation != nil)
                    if let invitation = model.invitation {
                        code(invitation)
                    } else {
                        Button(Loc.t("Show one-time QR code", "Показать одноразовый QR-код")) { model.showCode(label) }
                            .disabled(label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            if !model.devices.isEmpty { saved }
            computers
        }
        .formStyle(.grouped)
    }

    private var saved: some View {
        Section(Loc.t("Paired devices", "Связанные устройства")) {
            ForEach(model.devices) { device in
                HStack {
                    Text(device.label)
                    Spacer()
                    Button(Loc.t("Revoke…", "Отозвать…"), role: .destructive) {
                        removing = device
                        showChoice = true
                    }.disabled(model.busy)
                }
            }
        }
    }

    private var computers: some View {
        Section {
            LabeledContent(Loc.t("This Mac", "Этот Mac"), value: "Agent Notch  ·  Orca")
            ForEach(model.choices, id: \.id) { choice in
                Toggle(choice.name, isOn: Binding(
                    get: { model.selected.contains(choice.id) },
                    set: { model.setComputer(choice.id, on: $0) }
                ))
                .help(choice.id)
                .disabled(!model.selected.contains(choice.id) && model.selected.count + 1 >= MobileSnapshot.maxHosts)
            }
            if model.searched && model.choices.isEmpty {
                Text(Loc.t("Orca has no paired computers.", "В Orca нет связанных машин."))
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button(Loc.t("Find paired Orca computers", "Показать связанные машины Orca")) {
                    Task { await model.findComputers() }
                }.disabled(model.finding)
                if model.finding { ProgressView().controlSize(.small) }
            }
        } header: {
            Text(Loc.t("Computers", "Машины"))
        } footer: {
            Text(Loc.t("Only selected Orca computers are queried. Your selection clears when you quit. SSH profiles are excluded.",
                       "Agent Notch опрашивает только отмеченные машины Orca до выхода из приложения. Профили SSH пропускает."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func code(_ invitation: MobileInvitation) -> some View {
        HStack(spacing: 15) {
            if let image = MobileQR.image(invitation.payload) {
                Image(decorative: image, scale: 1)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 198, height: 198)
                    .padding(2)
                    .background(.white, in: RoundedRectangle(cornerRadius: 9))
            } else {
                Label(Loc.t("Can’t display the code. Cancel and try again.",
                            "Не удалось показать код. Отмените и попробуйте ещё раз."),
                      systemImage: "exclamationmark.triangle")
                    .frame(width: 198)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(Loc.t("In Agent Notch on iPhone or iPad, tap Scan Mac code.",
                           "Откройте Agent Notch на устройстве и нажмите «Сканировать QR-код»."))
                    .fixedSize(horizontal: false, vertical: true)
                Text(Loc.t("Code expires in two minutes.", "Код действует две минуты."))
                    .font(.caption).foregroundStyle(.secondary)
                Button(Loc.t("Hide and cancel", "Скрыть и отменить")) { model.closeCode() }
            }
        }
        .padding(.vertical, 6)
    }
}
