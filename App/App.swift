import SwiftUI
import WebKit
import AVFoundation
import MultipeerConnectivity

@main
struct ZymoviKotykyApp: App {
    init() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
    }
    var body: some Scene {
        WindowGroup {
            GameView()
                .ignoresSafeArea()
                .background(Color.black)
                .statusBarHidden(true)
        }
    }
}

/// Зв'язок між двома iPhone поруч (як AirDrop), без інтернету.
final class PeerLink: NSObject, WKScriptMessageHandler, MCSessionDelegate, MCNearbyServiceAdvertiserDelegate, MCNearbyServiceBrowserDelegate {
    weak var web: WKWebView?
    private let serviceType = "zk-rp"
    private let me = MCPeerID(displayName: String(UIDevice.current.name.prefix(30)))
    private lazy var session: MCSession = {
        let s = MCSession(peer: me, securityIdentity: nil, encryptionPreference: .none)
        s.delegate = self
        return s
    }()
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let cmd = body["cmd"] as? String else { return }
        switch cmd {
        case "host":
            stopDiscovery()
            let a = MCNearbyServiceAdvertiser(peer: me, discoveryInfo: nil, serviceType: serviceType)
            a.delegate = self
            a.startAdvertisingPeer()
            advertiser = a
            emit(["ev": "status", "s": "hosting"])
        case "join":
            stopDiscovery()
            let b = MCNearbyServiceBrowser(peer: me, serviceType: serviceType)
            b.delegate = self
            b.startBrowsingForPeers()
            browser = b
            emit(["ev": "status", "s": "searching"])
        case "send":
            guard let text = body["data"] as? String, let data = text.data(using: .utf8), !session.connectedPeers.isEmpty else { return }
            let reliable = (body["rel"] as? Bool) ?? false
            try? session.send(data, toPeers: session.connectedPeers, with: reliable ? .reliable : .unreliable)
        case "leave":
            stopDiscovery()
            session.disconnect()
            emit(["ev": "status", "s": "idle"])
        default:
            break
        }
    }

    private func stopDiscovery() {
        advertiser?.stopAdvertisingPeer(); advertiser = nil
        browser?.stopBrowsingForPeers(); browser = nil
    }

    private func emit(_ obj: [String: Any]) {
        guard let json = try? JSONSerialization.data(withJSONObject: obj),
              let text = String(data: json, encoding: .utf8) else { return }
        DispatchQueue.main.async { [weak self] in
            self?.web?.evaluateJavaScript("window.mpRecv && window.mpRecv(\(text))", completionHandler: nil)
        }
    }

    // MARK: advertiser
    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID, withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        invitationHandler(true, session)
    }
    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        emit(["ev": "status", "s": "error", "m": error.localizedDescription])
    }

    // MARK: browser
    func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        emit(["ev": "status", "s": "found", "name": peerID.displayName])
        browser.invitePeer(peerID, to: session, withContext: nil, timeout: 20)
    }
    func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {}
    func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        emit(["ev": "status", "s": "error", "m": error.localizedDescription])
    }

    // MARK: session
    func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        switch state {
        case .connected:
            stopDiscovery()
            emit(["ev": "status", "s": "connected", "name": peerID.displayName])
        case .connecting:
            emit(["ev": "status", "s": "connecting", "name": peerID.displayName])
        case .notConnected:
            emit(["ev": "status", "s": "disconnected", "name": peerID.displayName])
        @unknown default:
            break
        }
    }
    func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        if let text = String(data: data, encoding: .utf8) {
            emit(["ev": "data", "d": text])
        }
    }
    func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
    func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}
    func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
}

struct GameView: UIViewRepresentable {
    func makeCoordinator() -> PeerLink { PeerLink() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.websiteDataStore = .default()
        config.userContentController.add(context.coordinator, name: "mp")
        let web = WKWebView(frame: .zero, configuration: config)
        context.coordinator.web = web
        web.isOpaque = false
        web.backgroundColor = .black
        web.scrollView.isScrollEnabled = false
        web.scrollView.bounces = false
        web.scrollView.contentInsetAdjustmentBehavior = .never
        if let url = Bundle.main.url(forResource: "index", withExtension: "html") {
            web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
        return web
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
