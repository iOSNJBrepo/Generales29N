import SwiftUI
import UIKit
import WebKit

/// Una petición de datos capturada en la web oficial.
struct CapturedRequest: Identifiable, Hashable {
    let id = UUID()
    let url: String
    let status: Int
    let contentType: String
    let snippet: String
    let length: Int
    let at = Date()

    var looksLikeData: Bool {
        url.hasPrefix("discovery:") || contentType.contains("json") || url.contains(".json") || snippet.hasPrefix("{") || snippet.hasPrefix("[")
    }
}

@MainActor
final class ExplorerModel: NSObject, ObservableObject, WKScriptMessageHandler, WKNavigationDelegate {
    @Published var requests: [CapturedRequest] = []
    @Published var pageTitle = ""
    @Published var currentURL = ""
    @Published var onlyData = true
    private var seen = Set<String>()

    static let startURL = URL(string: "https://resultados.29neleccionesgenerales.com/")!

    /// Script que intercepta fetch y XMLHttpRequest y envía cada respuesta a la app.
    static let hook = """
    (function(){
      if (window.__capHook) return; window.__capHook = true;
      function send(url, status, ct, text){
        try {
          var u = String(url);
          var full = /backend-difu|discovery:/.test(u);
          window.webkit.messageHandlers.capture.postMessage({
            url: u, status: status|0, ct: String(ct||''),
            len: (text||'').length, snippet: String(text||'').slice(0, full ? 400000 : 6000)
          });
        } catch(e){}
      }
      window.__capSend = send;
      var of = window.fetch;
      window.__origFetch = of ? of.bind(window) : null;
      if (of) {
        window.fetch = function(input, init){
          var u = (typeof input === 'string') ? input : (input && input.url) || '';
          return of.apply(this, arguments).then(function(resp){
            try {
              var ct = resp.headers.get('content-type') || '';
              resp.clone().text().then(function(t){ send(resp.url || u, resp.status, ct, t); }).catch(function(){});
            } catch(e){}
            return resp;
          });
        };
      }
      var oOpen = XMLHttpRequest.prototype.open, oSend = XMLHttpRequest.prototype.send;
      XMLHttpRequest.prototype.open = function(m, u){ this.__u = u; return oOpen.apply(this, arguments); };
      XMLHttpRequest.prototype.send = function(){
        var x = this;
        x.addEventListener('load', function(){
          var t = '';
          try { t = (x.responseType === '' || x.responseType === 'text') ? x.responseText :
                     (x.responseType === 'json' ? JSON.stringify(x.response) : '[' + x.responseType + ']'); } catch(e){}
          send(x.responseURL || x.__u, x.status, x.getResponseHeader('content-type'), t);
        });
        return oSend.apply(this, arguments);
      };
    })();
    """

    /// Lee el código JavaScript de la web y extrae las rutas de su backend.
    static let discovery = """
    return await (async function(){
      var send = window.__capSend || function(){};
      var res = performance.getEntriesByType('resource').map(function(e){ return e.name; });
      var scripts = Array.prototype.map.call(document.scripts, function(s){ return s.src; }).filter(Boolean);
      res.forEach(function(r){ if (/\\.m?js(\\?|$)/.test(r) && scripts.indexOf(r) < 0) scripts.push(r); });
      var found = {};
      var reA = /["'`]([^"'`\\s]{0,160}(?:backend-difu|difu\\/|\\/web\\/get|\\.json)[^"'`\\s]{0,160})["'`]/g;
      var reB = /["'`]((?:get|load|fetch)[A-Z][A-Za-z0-9]{2,60})["'`]/g;
      for (var i = 0; i < scripts.length; i++) {
        try {
          var t = await (await window.__origFetch(scripts[i])).text();
          var m;
          while ((m = reA.exec(t))) found[m[1]] = 1;
          while ((m = reB.exec(t))) found[m[1]] = 1;
          var ctx = [];
          ['backend-difu', 'getConfig', 'numeroDeAvance'].forEach(function(term){
            var idx = 0;
            while ((idx = t.indexOf(term, idx)) >= 0 && ctx.length < 80) {
              ctx.push(term + ' » ' + t.slice(Math.max(0, idx - 300), idx + 500).replace(/\\s+/g, ' '));
              idx += term.length;
            }
          });
          if (ctx.length) found['__CONTEXTO ' + scripts[i] + '__\\n' + ctx.join('\\n---\\n')] = 1;
        } catch(e) { found['ERROR ' + scripts[i] + ': ' + e] = 1; }
      }
      send('discovery://endpoints', 200, 'text/plain',
        'SCRIPTS:\\n' + scripts.join('\\n') +
        '\\n\\nRECURSOS:\\n' + res.join('\\n') +
        '\\n\\nRUTAS:\\n' + Object.keys(found).sort().join('\\n'));
      return scripts.length;
    })();
    """

    weak var webView: WKWebView?
    @Published var analyzing = false

    func analyzeCode() {
        guard let wv = webView else { return }
        analyzing = true
        wv.callAsyncJavaScript(Self.discovery, arguments: [:], in: nil, in: .page) { [weak self] _ in
            Task { @MainActor in self?.analyzing = false }
        }
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let d = message.body as? [String: Any], let url = d["url"] as? String else { return }
        let snippet = d["snippet"] as? String ?? ""
        let key = url + "|" + String(snippet.prefix(200))
        guard !seen.contains(key) else { return }
        seen.insert(key)
        let r = CapturedRequest(url: url,
                                status: (d["status"] as? NSNumber)?.intValue ?? 0,
                                contentType: d["ct"] as? String ?? "",
                                snippet: snippet,
                                length: (d["len"] as? NSNumber)?.intValue ?? snippet.count)
        requests.insert(r, at: 0)
        if requests.count > 400 { requests.removeLast(requests.count - 400) }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        pageTitle = webView.title ?? ""
        currentURL = webView.url?.absoluteString ?? ""
        if !requests.contains(where: { $0.url.hasPrefix("discovery:") }) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.analyzeCode() }
        }
    }

    var visible: [CapturedRequest] { onlyData ? requests.filter(\.looksLikeData) : requests }

    /// Informe de texto para copiar y compartir.
    func report() -> String {
        var lines = ["Informe de peticiones · \(Date().formatted(date: .abbreviated, time: .standard))",
                     "Página: \(currentURL)", ""]
        let unique = Dictionary(grouping: requests, by: \.url)
        for (url, items) in unique.sorted(by: { $0.key < $1.key }) {
            let r = items[0]
            lines.append("• \(r.status) \(r.contentType) \(r.length) bytes")
            lines.append("  \(url)")
            if url.hasPrefix("discovery:") || url.contains("backend-difu") {
                lines.append(r.snippet)
            } else if r.looksLikeData && !url.contains("firebaseinstallations") {
                lines.append("  " + String(r.snippet.prefix(1500)).replacingOccurrences(of: "\n", with: " "))
            }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }
}

struct ExplorerWebView: UIViewRepresentable {
    let model: ExplorerModel

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        let ucc = WKUserContentController()
        ucc.addUserScript(WKUserScript(source: ExplorerModel.hook, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        ucc.add(model, name: "capture")
        cfg.userContentController = ucc
        cfg.websiteDataStore = .default()
        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.navigationDelegate = model
        model.webView = wv
        wv.allowsBackForwardNavigationGestures = true
        wv.load(URLRequest(url: ExplorerModel.startURL))
        return wv
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

struct OfficialExplorerView: View {
    @EnvironmentObject var settings: AppSettings
    @StateObject private var model = ExplorerModel()
    @State private var showWeb = true
    @State private var copied = false

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $showWeb) {
                Text("Web oficial").tag(true)
                Text("Peticiones (\(model.visible.count))").tag(false)
            }
            .pickerStyle(.segmented)
            .padding(8)

            ZStack {
                ExplorerWebView(model: model)
                    .opacity(showWeb ? 1 : 0)
                if !showWeb {
                    List {
                        Section {
                            Toggle("Solo datos (JSON)", isOn: $model.onlyData)
                            Button(model.analyzing ? "Analizando código…" : "Analizar código de la web (rutas del backend)") {
                                model.analyzeCode()
                            }
                            .disabled(model.analyzing)
                            Button(copied ? "¡Copiado!" : "Copiar informe completo") {
                                UIPasteboard.general.string = model.report()
                                copied = true
                            }
                            ShareLink("Compartir informe", item: model.report())
                        } footer: {
                            Text("Navega por la web oficial (Congreso, Senado, provincias, participación…) y luego copia el informe para que se pueda adaptar la app a su formato exacto.")
                        }
                        ForEach(model.visible) { r in
                            NavigationLink {
                                CapturedDetail(r: r)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(r.url).font(.caption.monospaced()).lineLimit(3)
                                    Text("\(r.status) · \(r.contentType) · \(r.length) bytes")
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
        }
        .navigationTitle("Explorar web oficial")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct CapturedDetail: View {
    let r: CapturedRequest
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section("URL") {
                Text(r.url).font(.caption.monospaced()).textSelection(.enabled)
                Button("Copiar URL") { UIPasteboard.general.string = r.url }
                Button("Usar como fuente de datos") {
                    settings.officialTemplate = r.url
                    settings.provider = .oficial
                    dismiss()
                }
            }
            Section {
                Button("Copiar respuesta completa") { UIPasteboard.general.string = r.snippet }
            }
            Section("Respuesta (\(r.length) bytes)") {
                Text(r.snippet).font(.caption2.monospaced()).textSelection(.enabled)
            }
        }
        .navigationTitle("Petición")
        .navigationBarTitleDisplayMode(.inline)
    }
}
