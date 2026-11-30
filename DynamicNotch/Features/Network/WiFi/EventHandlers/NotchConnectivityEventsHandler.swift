import SwiftUI

@MainActor
final class NotchConnectivityEventsHandler {
    private let notchViewModel: NotchViewModel
    private let bluetoothViewModel: BluetoothViewModel
    private let wifiViewModel: WifiViewModel
    private let vpnViewModel: VpnViewModel
    private let settingsViewModel: SettingsViewModel

    private var hotspotTask: Task<Void, Never>?
    private var internetTask: Task<Void, Never>?
    var wifiEventDelay: TimeInterval

    init(
        notchViewModel: NotchViewModel,
        bluetoothViewModel: BluetoothViewModel,
        wifiViewModel: WifiViewModel,
        vpnViewModel: VpnViewModel,
        settingsViewModel: SettingsViewModel,
        wifiEventDelay: TimeInterval = 5.0
    ) {
        self.notchViewModel = notchViewModel
        self.bluetoothViewModel = bluetoothViewModel
        self.wifiViewModel = wifiViewModel
        self.vpnViewModel = vpnViewModel
        self.settingsViewModel = settingsViewModel
        self.wifiEventDelay = wifiEventDelay
    }

    func cancelPendingWifiEvents() {
        hotspotTask?.cancel()
        hotspotTask = nil
        internetTask?.cancel()
        internetTask = nil
    }

    func handleBluetooth(_ event: BluetoothEvent) {
        switch event {
        case .connected:
            guard settingsViewModel.isTemporaryActivityEnabled(.bluetooth) else { return }
            notchViewModel.send(
                .showTemporaryNotification(
                    BluetoothConnectedNotchContent(
                        bluetoothViewModel: bluetoothViewModel,
                        settings: settingsViewModel.connectivity,
                        applicationSettings: settingsViewModel.application
                    ),
                    duration: settingsViewModel.temporaryActivityDuration(for: .bluetooth)
                )
            )
        }
    }

    /// A hotspot event replaces only a waiting hotspot event, and an internet event replaces only a waiting internet
    /// event. A hotspot that ends usually takes the connection with it, and the internet event must not cancel the
    /// hide.
    func handleWifi(_ event: WifiEvent) {
        switch event {
        case .hotspotActive, .hotspotHide:
            hotspotTask?.cancel()
            hotspotTask = delayedWifiTask(for: event)
        case .noInternetConnection:
            internetTask?.cancel()
            internetTask = delayedWifiTask(for: event)
        }
    }

    private func delayedWifiTask(for event: WifiEvent) -> Task<Void, Never> {
        Task { @MainActor [weak self] in
            if let delay = self?.wifiEventDelay, delay > 0 {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
            guard let self, !Task.isCancelled else { return }

            if event == .noInternetConnection && self.wifiViewModel.isInternetAvailable {
                return
            }

            self.executeWifiEvent(event)
        }
    }

    private func executeWifiEvent(_ event: WifiEvent) {
        switch event {
        case .noInternetConnection:
            guard settingsViewModel.connectivity.isNoInternetTemporaryActivityEnabled else { return }
            notchViewModel.send(
                .showTemporaryNotification(
                    NoInternetConnectionContent(
                        onDismiss: { [weak self] in
                            self?.notchViewModel.hideTemporaryNotification()
                        }
                    ),
                    duration: .infinity
                )
            )

        case .hotspotActive:
            guard settingsViewModel.isLiveActivityEnabled(.hotspot) else { return }
            notchViewModel.send(
                .showLiveActivity(
                    HotspotActiveContent(
                        settingsViewModel: settingsViewModel,
                        wifiViewModel: wifiViewModel
                    )
                )
            )

        case .hotspotHide:
            notchViewModel.send(.hideLiveActivity(id: NotchContentRegistry.Wifi.hotspot.id))
        }
    }

    func handleVpn(_ event: VpnEvent) {
        switch event {
        case .vpnConnected:
            guard settingsViewModel.isLiveActivityEnabled(.vpn) else { return }
            guard !settingsViewModel.isVpnSettingsTabActive else { return }
            notchViewModel.send(
                .showLiveActivity(
                    VpnActiveNotchContent(
                        vpnViewModel: vpnViewModel,
                        notchViewModel: notchViewModel
                    )
                )
            )
        case .vpnDisconnected:
            notchViewModel.send(.hideLiveActivity(id: NotchContentRegistry.Vpn.vpn.id))
        }
    }
}
