import NotchCore
import SwiftUI

/// A sheet page, not another window. Concealing Settings discards the scope,
/// the device names and the user's choice, including during a preflight.
struct MobileTransferPicker: View {
    private typealias Device = MobileDeviceTransfer.Device
    private enum Page {
        case loading, choose, review(Device), sending(Device)
        case success(Device, MobileDeviceTransfer.Receipt)
        case problem(Device?, MobileDeviceTransfer.Failure)
    }

    @ObservedObject var model: MobileSharing
    let scope: MobilePublish.OneTimeScope
    @State private var page: Page = .loading
    @State private var request = UUID()
    @State private var devices: [Device] = []

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section(Loc.t("One-time snapshot", "Разовый снимок")) {
                    switch page {
                    case .loading:
                        progress(Loc.t("Looking for paired devices in Xcode…", "Ищу устройства, связанные с Xcode…"))
                    case .choose:
                        if devices.isEmpty {
                            Text(Loc.t("Connect an unlocked iPhone or iPad to this Mac and pair it in Xcode.",
                                       "Подключите разблокированный iPhone или iPad к этому Mac и свяжите его с Xcode."))
                        }
                        ForEach(devices) { device in
                            HStack {
                                destination(device)
                                Spacer()
                                Button(Loc.t("Choose", "Выбрать")) { page = .review(device) }
                                    .accessibilityLabel(Loc.t("Choose \(device.name), ID ending in \(device.identifierSuffix)",
                                                              "Выбрать \(device.name), номер заканчивается на \(device.identifierSuffix)"))
                            }
                        }
                    case .review(let device):
                        destination(device)
                        LabeledContent(Loc.t("Computers", "Машины"), value: computers)
                        Text(Loc.t("The device will save project names, short task titles and statuses. Agent Notch will restart on \(device.name).",
                                   "Устройство сохранит названия проектов, короткие названия задач и статусы. Agent Notch на «\(device.name)» перезапустится."))
                        Text(Loc.t("Unlock the device first. An existing network connection takes priority over this snapshot.",
                                   "Разблокируйте устройство. Если оно уже связано с Mac по сети, приоритет у этого подключения."))
                            .foregroundStyle(.secondary)
                    case .sending(let device):
                        destination(device)
                        progress(Loc.t("Keep the device unlocked until the list appears.",
                                       "Не блокируйте устройство, пока не откроется список."))
                    case .success(let device, let receipt):
                        destination(device)
                        Label(Loc.t("Snapshot opened", "Снимок открыт"), systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green).fontWeight(.semibold)
                        LabeledContent(Loc.t("On the list", "В списке"), value: "\(receipt.visible)")
                        LabeledContent(Loc.t("Total agents", "Всего агентов"), value: "\(receipt.agents)")
                        LabeledContent(Loc.t("Computers", "Машины"), value: "\(receipt.computers)")
                    case .problem(let device, let failure):
                        if let device { destination(device) }
                        Label(message(failure), systemImage: "exclamationmark.triangle")
                    }
                }
                if case .choose = page, !devices.isEmpty {
                    Text(Loc.t("Check the end of the identifier in Xcode → Window → Devices and Simulators. Offline devices may also appear.",
                               "Сверьте конец идентификатора в Xcode → Window → Devices and Simulators. В списке могут быть и устройства без связи."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Button(model.busy && !model.committing ? SettingsText.cancel : Loc.t("Back to settings", "К настройкам")) {
                    model.closePicker()
                }
                .disabled(model.committing)
                Spacer()
                switch page {
                case .choose, .problem:
                    Button(Loc.t("Refresh devices", "Обновить список")) { refresh() }
                case .review(let device):
                    Button(SettingsText.cancel) { page = .choose }
                    Button(Loc.t("Send snapshot", "Отправить снимок")) {
                        page = .sending(device)
                        request = UUID()
                    }.buttonStyle(.borderedProminent)
                default: EmptyView()
                }
            }.padding(.horizontal, 20).padding(.vertical, 14)
        }
        .task(id: request) { await perform() }
    }

    private var computers: String {
        let others = model.choices.filter { model.selected.contains($0.id) }.map(\.name)
        return ([Loc.t("This Mac", "Этот Mac")] + others).joined(separator: ", ")
    }

    private func destination(_ device: Device) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: device.name).fontWeight(.medium)
                if device.name != device.model {
                    Text(verbatim: device.model).font(.caption).foregroundStyle(.secondary)
                }
                Text(verbatim: "UDID …\(device.identifierSuffix)").font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        } icon: { Image(systemName: device.isTablet ? "ipad" : "iphone") }
    }

    private func progress(_ text: String) -> some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(text)
        }
    }

    private func refresh() {
        page = .loading
        request = UUID()
    }

    @MainActor private func perform() async {
        let current = request
        let result: Page
        switch page {
        case .loading:
            do {
                let discovered = try await MobileDeviceTransfer().devices()
                guard !Task.isCancelled, request == current, model.picker?.id == scope.id else { return }
                devices = discovered
                result = .choose
            } catch {
                result = .problem(nil, .unavailable)
            }
        case .sending(let device):
            do {
                let receipt = try await model.sendOnce(to: device, scope: scope)
                result = .success(device, receipt)
            } catch {
                result = .problem(device, error as? MobileDeviceTransfer.Failure ?? .interrupted)
            }
        default: return
        }
        guard !Task.isCancelled, request == current, model.picker?.id == scope.id else { return }
        page = result
    }

    private func message(_ failure: MobileDeviceTransfer.Failure) -> String {
        switch failure {
        case .unavailable:
            Loc.t("Xcode couldn’t reach the device list or the device. Check the connection and that the full Xcode app is installed.",
                  "Нет связи с Xcode или устройством. Проверьте подключение и убедитесь, что установлен полный Xcode.")
        case .locked:
            Loc.t("Unlock the device and choose it again. Nothing was sent.",
                  "Разблокируйте устройство и выберите его снова. Снимок не отправлен.")
        case .notReady:
            Loc.t("Check the pairing and Developer Mode in Xcode, then refresh the list.",
                  "Проверьте связь с Xcode и режим разработчика на устройстве. Затем обновите список.")
        case .missingApp:
            Loc.t("Install the personal build of Agent Notch on this device with Xcode.",
                  "Установите на это устройство личную сборку Agent Notch через Xcode.")
        case .interrupted:
            Loc.t("Nothing was sent. Check the filters and selected computers, then reopen the picker.",
                  "Снимок не отправлен. Вернитесь к настройкам, проверьте фильтры и выбранные машины.")
        case .unconfirmed:
            Loc.t("The snapshot may have arrived. Check the time and connection in Agent Notch on the device before sending again.",
                  "Снимок мог дойти, но подтверждения нет. Перед повтором проверьте время снимка и подключение в Agent Notch на устройстве.")
        }
    }
}
