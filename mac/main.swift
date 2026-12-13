// Mon Patrimoine : application Mac native (fenêtre WebKit, effet verre).
// Les données sont enregistrées dans ~/Library/Application Support/MonPatrimoine/
import Cocoa
import WebKit
import UniformTypeIdentifiers

let dataDir = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/MonPatrimoine", isDirectory: true)
let dataFile = dataDir.appendingPathComponent("donnees.json")
let keyFile = dataDir.appendingPathComponent(".cle-api")
let webDir = dataDir.appendingPathComponent("web", isDirectory: true)
let NATIVE_VERSION = 6
// Adresse GitHub des mises à jour (remplie dans Info.plist). Vide = pas de mise à jour en ligne.
let UPDATE_BASE = (Bundle.main.object(forInfoDictionaryKey: "MPUpdateBase") as? String ?? "").trimmingCharacters(in: .whitespaces)

// Sécurité : la page n'a AUCUN accès à internet. Toute requête http(s), websocket, etc. est bloquée
// par WebKit lui-même : même une mise à jour piégée ne pourrait pas envoyer tes données ailleurs.
let NETWORK_BLOCK_RULES = """
[{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}},
 {"trigger":{"url-filter":"^wss?://"},"action":{"type":"block"}},
 {"trigger":{"url-filter":"^ftp://"},"action":{"type":"block"}}]
"""

// Fichiers de données lisibles par toi seul
func protect(_ url: URL) { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path) }

// ---------- Mises à jour automatiques ----------
// Au démarrage (et via le menu), l'app cherche dans Téléchargements un « MonPatrimoine-source… »
// (dossier ou zip) plus récent. L'interface se met à jour seule ; si la partie Mac a changé,
// l'app propose de se réinstaller toute seule.
func metaVersion(_ name: String, in dir: URL) -> Int {
    guard let html = try? String(contentsOf: dir.appendingPathComponent("index.html"), encoding: .utf8),
          let r = html.range(of: "name=\"\(name)\" content=\"", options: .literal) else { return 0 }
    return Int(html[r.upperBound...].prefix { $0.isNumber }) ?? 0
}
let bundleWeb = Bundle.main.resourceURL!.appendingPathComponent("web", isDirectory: true)
func activeWebDir() -> URL {
    metaVersion("app-version", in: webDir) > metaVersion("app-version", in: bundleWeb) ? webDir : bundleWeb
}
struct Candidate { let dir: URL; let web: Int; let native: Int }
var downloadsBlocked = false
// Lit un zip ou un dossier « MonPatrimoine-source »
func candidate(at it: URL) -> Candidate? {
    let fm = FileManager.default
    var dir = it
    if it.pathExtension.lowercased() == "zip" {
        let tmp = fm.temporaryDirectory.appendingPathComponent("mp-maj-\(it.deletingPathExtension().lastPathComponent.replacingOccurrences(of: " ", with: "_"))", isDirectory: true)
        try? fm.removeItem(at: tmp)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-x", "-k", it.path, tmp.path]
        do { try p.run(); p.waitUntilExit() } catch { return nil }
        dir = tmp.appendingPathComponent("MonPatrimoine-source", isDirectory: true)
        if !fm.fileExists(atPath: dir.appendingPathComponent("index.html").path) { dir = tmp }
    } else if !fm.fileExists(atPath: dir.appendingPathComponent("index.html").path) {
        let inner = dir.appendingPathComponent("MonPatrimoine-source", isDirectory: true)
        if fm.fileExists(atPath: inner.appendingPathComponent("index.html").path) { dir = inner }
    }
    let w = metaVersion("app-version", in: dir)
    return w > 0 ? Candidate(dir: dir, web: w, native: metaVersion("native-version", in: dir)) : nil
}
func findUpdate() -> Candidate? {
    let fm = FileManager.default
    let dl = fm.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true)
    guard let items = try? fm.contentsOfDirectory(at: dl, includingPropertiesForKeys: [.contentModificationDateKey]) else { downloadsBlocked = true; return nil }
    downloadsBlocked = false
    let installed = (try? bundleWeb.appendingPathComponent("index.html").resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    var best: Candidate? = nil
    for it in items where it.lastPathComponent.hasPrefix("MonPatrimoine-source") {
        if it.pathExtension.lowercased() == "zip" {
            let mod = (try? it.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if mod < installed { continue }
        }
        if let c = candidate(at: it), c.web > (best?.web ?? 0) { best = c }
    }
    return best
}

// Barre invisible en haut de la fenêtre : permet de la déplacer et de l'agrandir (double-clic)
final class DragBar: NSView {
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { window?.zoom(nil) } else { window?.performDrag(with: event) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, WKScriptMessageHandler, WKScriptMessageHandlerWithReply,
                         WKUIDelegate, WKNavigationDelegate {
    var window: NSWindow!
    var web: WKWebView!
    var shieldOn = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        try? FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        var json = "{}"
        if let d = try? Data(contentsOf: dataFile),
           (try? JSONSerialization.jsonObject(with: d)) is [String: Any],
           let s = String(data: d, encoding: .utf8) {
            json = s
        }
        let uc = WKUserContentController()
        protect(dataFile); protect(dataDir)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dataDir.path)
        uc.addUserScript(WKUserScript(source: "window.__NATIVE__=true;window.__PATRIMOINE__=\(json);",
                                      injectionTime: .atDocumentStart, forMainFrameOnly: true))
        uc.add(self, name: "store")
        uc.addScriptMessageHandler(self, contentWorld: .page, name: "native")
        let cfg = WKWebViewConfiguration()
        cfg.userContentController = uc

        let frame = NSRect(x: 0, y: 0, width: 1280, height: 860)
        window = NSWindow(contentRect: frame,
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        window.title = "Mon Patrimoine"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = false
        window.minSize = NSSize(width: 420, height: 500)

        // Fond en verre dépoli (le bureau transparaît derrière l'app)
        let glass = NSVisualEffectView(frame: frame)
        glass.material = .sidebar
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.autoresizingMask = [.width, .height]
        window.contentView = glass

        web = WKWebView(frame: glass.bounds, configuration: cfg)
        web.autoresizingMask = [.width, .height]
        web.setValue(false, forKey: "drawsBackground")
        web.uiDelegate = self
        web.navigationDelegate = self
        glass.addSubview(web)

        let bar = DragBar(frame: NSRect(x: 80, y: glass.bounds.height - 30, width: glass.bounds.width - 80, height: 30))
        bar.autoresizingMask = [.width, .minYMargin]
        glass.addSubview(bar)

        window.center()
        _ = window.setFrameAutosaveName("MonPatrimoineFenetre")
        window.makeKeyAndOrderFront(nil)

        buildMenu()
        NSApp.activate(ignoringOtherApps: true)
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "mp-bloque-internet-v2", encodedContentRuleList: NETWORK_BLOCK_RULES) { list, err in
            DispatchQueue.main.async {
                if let list = list { uc.add(list); self.shieldOn = true; self.loadPage() }
                else {
                    // Par prudence, la page (et donc tes données) ne s'affiche pas sans le blocage réseau,
                    // mais l'app cherche quand même une version corrigée sur GitHub.
                    let a = NSAlert(); a.messageText = "Protection réseau indisponible"
                    a.informativeText = "Tes données restent masquées tant que la protection n'est pas active. L'app va chercher une version corrigée.\n\nDétail : \(err?.localizedDescription ?? "inconnu")"
                    a.beginSheetModal(for: self.window) { _ in self.checkOnline(manual: true) }
                    return
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.checkOnline(manual: false) }
            }
        }
    }

    // ---------- Mises à jour en ligne (GitHub) ----------
    func fetch(_ path: String, _ done: @escaping (Data?) -> Void) {
        guard !UPDATE_BASE.isEmpty, let u = URL(string: UPDATE_BASE + path + "?t=\(Int(Date().timeIntervalSince1970))") else { done(nil); return }
        var req = URLRequest(url: u); req.cachePolicy = .reloadIgnoringLocalCacheData; req.timeoutInterval = 30
        URLSession.shared.dataTask(with: req) { d, r, _ in
            let ok = (r as? HTTPURLResponse)?.statusCode == 200
            DispatchQueue.main.async { done(ok ? d : nil) }
        }.resume()
    }

    func checkOnline(manual: Bool) {
        guard !UPDATE_BASE.isEmpty else { if manual { runUpdate(nil) }; return }
        fetch("index.html") { data in
            let cur = metaVersion("app-version", in: activeWebDir())
            guard let data = data, let html = String(data: data, encoding: .utf8) else {
                if manual { self.info("Pas de connexion", "Impossible de joindre le serveur de mises à jour. Version installée : \(cur).") }
                return
            }
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("mp-online", isDirectory: true)
            try? FileManager.default.removeItem(at: tmp)
            try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
            try? html.write(to: tmp.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
            let v = metaVersion("app-version", in: tmp), nv = metaVersion("native-version", in: tmp)
            // Contrôles : fichier complet et version plus récente
            guard v > cur, html.contains("</html>"), html.contains("window.__NATIVE__") || html.contains("NATIVE") else {
                if manual { self.info("Tu as déjà la dernière version", "Version \(cur).") }
                return
            }
            if nv > NATIVE_VERSION {
                self.offerNativeOnline(v)
                return
            }
            let c = Candidate(dir: tmp, web: v, native: nv)
            if self.checkWebUpdate(quiet: true, from: c) > 0 {
                self.loadPage()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    self.web.evaluateJavaScript("window.__UPDATED__=\(v);try{lastDel=null}catch(e){};document.dispatchEvent(new Event('mp-updated'))", completionHandler: nil)
                }
                if manual { self.info("Mise à jour installée", "Tu es maintenant sur la version \(v).") }
            }
        }
    }

    func info(_ t: String, _ m: String) {
        let a = NSAlert(); a.messageText = t; a.informativeText = m
        a.beginSheetModal(for: window, completionHandler: nil)
    }

    // La partie Mac a changé : on télécharge le code source et on le recompile, seulement avec ton accord
    func offerNativeOnline(_ v: Int) {
        let a = NSAlert()
        a.messageText = "Nouvelle version de l'app (\(v))"
        a.informativeText = "Cette mise à jour modifie aussi la partie Mac. L'app va télécharger son code depuis GitHub, le recompiler sur ton Mac et se rouvrir (environ 1 minute). Tes données ne bougent pas."
        a.addButton(withTitle: "Mettre à jour"); a.addButton(withTitle: "Plus tard")
        a.beginSheetModal(for: window) { r in
            guard r == .alertFirstButtonReturn, let zipURL = Bundle.main.object(forInfoDictionaryKey: "MPSourceZip") as? String, !zipURL.isEmpty else { return }
            let script = "set -e; T=$(mktemp -d); curl -fsSL \"$1\" -o \"$T/s.zip\"; cd \"$T\"; unzip -q s.zip; cd */mac; MP_AUTO=1 bash installer.sh"
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/bash")
            p.arguments = ["-c", "nohup bash -c '\(script)' maj \"$1\" > \"$HOME/Library/Logs/MonPatrimoine-maj.log\" 2>&1 &", "maj", zipURL]
            try? p.run()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { NSApp.terminate(nil) }
        }
    }

    var pendingNative: Candidate? = nil

    func loadPage() {
        guard shieldOn else { return }   // jamais de page sans le blocage réseau
        let res = activeWebDir()
        web.loadFileURL(res.appendingPathComponent("index.html"), allowingReadAccessTo: res)
    }

    // Copie la nouvelle interface ; renvoie le numéro de version installé (0 si rien de neuf)
    @discardableResult
    func checkWebUpdate(quiet: Bool, from given: Candidate? = nil) -> Int {
        guard let c = given ?? findUpdate() else { return 0 }
        if c.native > NATIVE_VERSION { pendingNative = c; return 0 }
        let cur = metaVersion("app-version", in: activeWebDir())
        guard c.web > cur else { return 0 }
        let fm = FileManager.default
        try? fm.removeItem(at: webDir)
        do {
            try fm.createDirectory(at: webDir, withIntermediateDirectories: true)
            for f in ["index.html", "jspdf.umd.min.js"] {
                let src = c.dir.appendingPathComponent(f)
                if fm.fileExists(atPath: src.path) { try fm.copyItem(at: src, to: webDir.appendingPathComponent(f)) }
            }
            if !fm.fileExists(atPath: webDir.appendingPathComponent("jspdf.umd.min.js").path) {
                try? fm.copyItem(at: bundleWeb.appendingPathComponent("jspdf.umd.min.js"), to: webDir.appendingPathComponent("jspdf.umd.min.js"))
            }
        } catch { try? fm.removeItem(at: webDir); return 0 }
        return c.web
    }

    func offerReinstall(_ c: Candidate) {
        let a = NSAlert()
        a.messageText = "Nouvelle version de l'app disponible"
        a.informativeText = "La version \(c.web) est prête. L'app va se reconstruire et se rouvrir toute seule (environ 30 secondes). Tes données ne bougent pas."
        a.addButton(withTitle: "Mettre à jour")
        a.addButton(withTitle: "Plus tard")
        a.beginSheetModal(for: window) { r in
            guard r == .alertFirstButtonReturn else { return }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/bash")
            p.arguments = ["-c", "cd \"$1\" && nohup bash installer.sh > \"$HOME/Library/Logs/MonPatrimoine-maj.log\" 2>&1 &", "maj", c.dir.path]
            p.environment = ProcessInfo.processInfo.environment.merging(["MP_AUTO": "1"]) { $1 }
            try? p.run()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { NSApp.terminate(nil) }
        }
    }

    @objc func menuPickUpdate() {
        let panel = NSOpenPanel()
        panel.message = "Choisis le zip ou le dossier « MonPatrimoine-source » que tu as téléchargé"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.zip, .folder]
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
        panel.beginSheetModal(for: window) { r in
            guard r == .OK, let u = panel.url else { return }
            guard let c = candidate(at: u) else {
                let a = NSAlert(); a.messageText = "Ce fichier n'est pas une mise à jour de Mon Patrimoine"
                a.beginSheetModal(for: self.window, completionHandler: nil); return
            }
            DispatchQueue.main.async { self.runUpdate(c) }
        }
    }

    @objc func menuCheckUpdate() { checkOnline(manual: true) }

    func runUpdate(_ given: Candidate?) {
        pendingNative = nil
        let v = checkWebUpdate(quiet: false, from: given)
        if let c = pendingNative { offerReinstall(c); return }
        if v > 0 {
            loadPage()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                self.web.evaluateJavaScript("window.__UPDATED__=\(v)", completionHandler: nil)
            }
            let a = NSAlert()
            a.messageText = "Mise à jour installée"
            a.informativeText = "Tu es maintenant sur la version \(v)."
            a.beginSheetModal(for: window, completionHandler: nil)
        } else {
            let a = NSAlert()
            let cur = metaVersion("app-version", in: activeWebDir())
            if given != nil {
                a.messageText = "Tu as déjà cette version (ou plus récente)"
                a.informativeText = "Version installée : \(cur)."
                a.beginSheetModal(for: window, completionHandler: nil); return
            }
            a.messageText = downloadsBlocked ? "L'app n'a pas accès à tes Téléchargements" : "Aucune nouvelle version trouvée"
            a.informativeText = "Version installée : \(cur). Choisis directement le zip que tu as téléchargé." + (downloadsBlocked ? " (Pour la recherche automatique : Réglages Système → Confidentialité et sécurité → Fichiers et dossiers → Mon Patrimoine → Téléchargements.)" : "")
            a.addButton(withTitle: "Choisir le fichier…")
            a.addButton(withTitle: "Fermer")
            a.beginSheetModal(for: window) { r in if r == .alertFirstButtonReturn { self.menuPickUpdate() } }
        }
    }

    // Enregistrement des données envoyées par la page
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "store", let s = message.body as? String else { return }
        try? s.write(to: dataFile, atomically: true, encoding: .utf8)
        protect(dataFile)
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        let backup = dataDir.appendingPathComponent("sauvegarde-\(f.string(from: Date())).json")
        if !FileManager.default.fileExists(atPath: backup.path) {
            try? s.write(to: backup, atomically: true, encoding: .utf8)
            protect(backup)
        }
    }

    // Demandes de la page qui attendent une réponse : assistant IA, clé API, PDF
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard let m = message.body as? [String: Any], let action = m["action"] as? String else {
            replyHandler(nil, "Demande invalide"); return
        }
        switch action {
        case "hasKey":
            replyHandler(readKey() != nil, nil)
        case "setKey":
            guard let k = (m["key"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), k.hasPrefix("sk-ant-") else {
                replyHandler(nil, "Clé invalide"); return
            }
            let save = {
                do {
                    try k.write(to: keyFile, atomically: true, encoding: .utf8)
                    protect(keyFile)
                    replyHandler(true, nil)
                } catch { replyHandler(nil, "Impossible d'enregistrer la clé") }
            }
            if readKey() == nil { save(); return }
            let a = NSAlert()
            a.messageText = "Remplacer ta clé API ?"
            a.informativeText = "Une clé est déjà enregistrée sur ce Mac. Ne confirme que si c'est toi qui viens de coller une nouvelle clé."
            a.addButton(withTitle: "Remplacer"); a.addButton(withTitle: "Annuler")
            a.beginSheetModal(for: window) { r in if r == .alertFirstButtonReturn { save() } else { replyHandler(nil, "Remplacement annulé") } }
        case "theme":
            // Le verre suit le thème choisi dans l'app, pas seulement celui du Mac
            let t = m["t"] as? String ?? "auto"
            NSApp.appearance = t == "light" ? NSAppearance(named: .aqua) : t == "dark" ? NSAppearance(named: .darkAqua) : nil
            replyHandler(true, nil)
        case "deleteKey":
            try? FileManager.default.removeItem(at: keyFile)
            replyHandler(true, nil)
        case "ai":
            callClaude(body: m["body"] as? String ?? "", reply: replyHandler)
        case "savePDF":
            savePDF(name: m["name"] as? String ?? "rapport.pdf", b64: m["b64"] as? String ?? "", reply: replyHandler)
        default:
            replyHandler(nil, "Action inconnue")
        }
    }

    func readKey() -> String? {
        guard let k = try? String(contentsOf: keyFile, encoding: .utf8) else { return nil }
        let t = k.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    func callClaude(body: String, reply: @escaping (Any?, String?) -> Void) {
        guard let key = readKey() else {
            reply(["status": 401, "body": "{\"error\":{\"message\":\"Aucune clé API\"}}"], nil); return
        }
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 600
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.setValue(key, forHTTPHeaderField: "x-api-key")
        req.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        req.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        req.httpBody = body.data(using: .utf8)
        URLSession.shared.dataTask(with: req) { data, resp, _ in
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let text = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            DispatchQueue.main.async { reply(["status": status, "body": text], nil) }
        }.resume()
    }

    func savePDF(name: String, b64: String, reply: @escaping (Any?, String?) -> Void) {
        guard let data = Data(base64Encoded: b64) else { reply(nil, "PDF invalide"); return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = name
        panel.directoryURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        panel.beginSheetModal(for: window) { r in
            guard r == .OK, let url = panel.url else { reply(nil, nil); return }
            do {
                try data.write(to: url)
                NSWorkspace.shared.open(url)
                reply(url.path, nil)
            } catch { reply(nil, "Impossible d'enregistrer le PDF") }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    // Choix d'un fichier (import CSV)
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.beginSheetModal(for: window) { r in completionHandler(r == .OK ? panel.urls : nil) }
    }

    // Boîtes de dialogue de la page (confirmations)
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let a = NSAlert()
        a.messageText = message
        a.addButton(withTitle: "OK")
        a.addButton(withTitle: "Annuler")
        a.beginSheetModal(for: window) { completionHandler($0 == .alertFirstButtonReturn) }
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let a = NSAlert()
        a.messageText = message
        a.beginSheetModal(for: window) { _ in completionHandler() }
    }

    // Les liens web s'ouvrent dans le navigateur
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let u = navigationAction.request.url else { decisionHandler(.cancel); return }
        if u.scheme == "https" && navigationAction.navigationType == .linkActivated { confirmOpen(u) }
        // La page ne peut naviguer que vers ses propres fichiers
        decisionHandler(u.isFileURL || u.scheme == "about" ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let u = navigationAction.request.url, u.scheme == "https" { confirmOpen(u) }
        return nil
    }

    func confirmOpen(_ u: URL) {
        let a = NSAlert()
        a.messageText = "Ouvrir ce lien dans ton navigateur ?"
        a.informativeText = u.absoluteString.count > 300 ? String(u.absoluteString.prefix(300)) + "…" : u.absoluteString
        a.addButton(withTitle: "Ouvrir"); a.addButton(withTitle: "Annuler")
        a.beginSheetModal(for: window) { r in if r == .alertFirstButtonReturn { NSWorkspace.shared.open(u) } }
    }

    func buildMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Rechercher une mise à jour", action: #selector(menuCheckUpdate), keyEquivalent: "u").target = self
        appMenu.addItem(withTitle: "Installer une mise à jour depuis un fichier…", action: #selector(menuPickUpdate), keyEquivalent: "U").target = self
        appMenu.addItem(withTitle: "Ouvrir le dossier des données", action: #selector(openData), keyEquivalent: "").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Masquer Mon Patrimoine", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Quitter Mon Patrimoine", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        main.addItem(editItem)
        let edit = NSMenu(title: "Édition")
        edit.addItem(withTitle: "Annuler", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Rétablir", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Couper", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copier", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Coller", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Tout sélectionner", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit

        let viewItem = NSMenuItem()
        main.addItem(viewItem)
        let view = NSMenu(title: "Présentation")
        view.addItem(withTitle: "Recharger", action: #selector(reload), keyEquivalent: "r").target = self
        viewItem.submenu = view

        let winItem = NSMenuItem()
        main.addItem(winItem)
        let wm = NSMenu(title: "Fenêtre")
        wm.addItem(withTitle: "Réduire", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        wm.addItem(withTitle: "Agrandir", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        winItem.submenu = wm
        NSApp.windowsMenu = wm

        NSApp.mainMenu = main
    }

    @objc func openData() { NSWorkspace.shared.open(dataDir) }
    @objc func reload() { loadPage() }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
