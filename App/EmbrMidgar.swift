import Foundation
import os
import EmbrCore
import MidgarBoardUI
import MidgarCommerce
import MidgarCore
import MidgarOffers
import MidgarPortal
import MidgarUI

/// The composition root of everything Embr shares with the other Midgar apps: the Midgar ID, the gateway
/// clients built on it, the anonymous signals client and the purchase engine. One instance lives for the
/// whole process, so there is one `Transaction.updates` listener and one identity.
final class EmbrMidgar: Sendable {
    /// The registry slug: the `X-App-ID` of every gateway call and the `app` of the ledger entries this app honours.
    static let appID = "embr"

    /// The bundle id the registry holds for the App Store record.
    static let bundleID = "com.guitaripod.embr"

    /// The log file name, kept from the retired per-app logger so the `ios-device-logs` workflow still finds it.
    static let logFileName = "embr.log"

    static let shared = EmbrMidgar()

    /// The Midgar ID client. Minted on first launch, attached on every later one, shared through the keychain group.
    let identity: MidgarIdentity

    /// The gateway client that carries the Midgar ID's bearer token, for the ledger and the portal's "Your Midgar".
    let account: MidgarHTTPClient

    /// The gateway client for Embr's own worker. It carries `X-App-ID` and nothing that identifies the person: the
    /// worker reads no credential and the Midgar ID has no business in a Twitch playback or report request.
    let worker: MidgarHTTPClient

    private init() {
        let configuration = MidgarHTTPConfiguration(appID: Self.appID)
        identity = MidgarIdentity(httpConfiguration: configuration, bundleID: Self.bundleID)
        account = MidgarHTTPClient(configuration: identity.authorizing(configuration))
        worker = MidgarHTTPClient(configuration: configuration)
    }

    /// The portal configuration of Settings: the authorized client, so "Your Midgar" shows what the person owns in
    /// the other apps and a cross-sell skips an app they already use.
    var portalConfig: MidgarPortal.MidgarConfig {
        MidgarPortal.MidgarConfig(placement: "settings", account: account)
    }

    /// Opens the log file. Call first thing at launch so nothing before the rest of the setup is lost.
    static func configureLogging() {
        MidgarLog.configure(fileName: logFileName)
    }

    /// Configures anonymous signals for the portal and starts the Midgar ID in the background, so the app holds one
    /// before the first tip needs it. Call once at launch. A test host or a demo capture talks to no Midgar service,
    /// unless the capture rehearses a campaign.
    @MainActor
    func start() {
        if Self.reachesMidgarServices || MidgarOffers.isRehearsing {
            MidgarOffers.configure(slug: Self.appID, shop: commerce)
        }
        guard Self.reachesMidgarServices else {
            MidgarLog.info("Midgar services not started: test host or demo world", category: .account)
            return
        }
        MidgarCrashReplyBanner.install()
        MidgarBugBoard.install(client: account) { await EmbrMidgar.shared.commerce.purchaseSummary }
        MidgarSignals.configure(configuration: MidgarHTTPConfiguration(appID: Self.appID))
        let identity = identity
        Task {
            do {
                _ = try await identity.midgarId
                MidgarLog.info("Midgar ID ready", category: .account)
            } catch {
                MidgarLog.info("Midgar ID not available yet: \(error)", category: .account)
            }
        }
    }

    /// Every product Embr sells: Founding Member (product id `supporter`) and Studio Pro's three plans.
    static let productIDs = [SupporterAPI.productID] + StudioProStore.productIDs

    /// Which entitlement each product grants.
    static let entitlementsByProduct: [String: String] = [SupporterAPI.productID: SupporterStore.entitlement]
        .merging(StudioProStore.productIDs.map { ($0, StudioProStore.entitlement) }) { first, _ in first }

    private let commerceStore = OSAllocatedUnfairLock<MidgarStore?>(initialState: nil)

    /// The one purchase engine of the process, made on first use. Creating a store starts its `Transaction.updates`
    /// listener, so both purchases share this one. Founding Member grants the `supporter` entitlement and every Studio
    /// Pro plan the `studio` one.
    var commerce: MidgarStore {
        commerceStore.withLock { store in
            if let store { return store }
            let made = MidgarStore(
                configuration: MidgarStoreConfiguration(
                    appID: Self.appID,
                    productIDs: Self.productIDs,
                    entitlementsByProduct: Self.entitlementsByProduct,
                    mode: .purchases
                ),
                identity: identity,
                http: account
            )
            store = made
            return made
        }
    }

    /// False inside an XCTest or Swift Testing host, in a DEBUG demo capture and in a DEBUG measuring run
    /// (`EMBR_NO_SERVICES=1`), which must not mint identities or send signals to the production services.
    static var reachesMidgarServices: Bool {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return false }
        #if DEBUG
        if DemoWorld.isActive || ProcessInfo.processInfo.environment["EMBR_NO_SERVICES"] == "1" { return false }
        #endif
        return true
    }
}
