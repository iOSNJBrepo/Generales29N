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
          ['backend-difu', 'getDayData', 'getScopeData', 'electoralMoment', 'escrutinioAnt', 'nv=J(', 'getMesas', 'getActa'].forEach(function(term){
            var idx = 0;
            while ((idx = t.indexOf(term, idx)) >= 0 && ctx.length < 120) {
              ctx.push(term + ' » ' + t.slice(Math.max(0, idx - 400), idx + 1600).replace(/\\s+/g, ' '));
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

    /// Prueba ligera del backend oficial: nomenclátor, catálogo de candidaturas y algunas combinaciones de getScopeData.
    static let probe = """
    return await (async function(){
      var send = window.__capSend || function(){};
      var F = window.__origFetch || fetch;
      var base = location.origin + '/backend-difu';
      function shape(v, d){
        if (d > 5) return '…';
        if (Array.isArray(v)) return v.length ? ['[' + v.length + ']', shape(v[0], d + 1)] : '[]';
        if (v && typeof v === 'object') { var o = {}; Object.keys(v).slice(0, 40).forEach(function(k){ o[k] = shape(v[k], d + 1); }); return o; }
        return (typeof v === 'string') ? ('"' + v.slice(0, 40) + '"') : v;
      }
      async function get(path){
        try {
          var r = await F(base + path, { headers: { 'Accept': 'application/json' } });
          var t = await r.text(); var j = null;
          try { j = JSON.parse(t); } catch(e){}
          return { status: r.status, text: t, json: j };
        } catch(e) { return { status: 0, text: String(e), json: null }; }
      }
      var out = [];
      var cfg = await get('/web/getConfig');
      var nom = await get('/nomenclator/getNomenclator');
      out.push('== getNomenclator ' + nom.status + ' (' + nom.text.length + ' bytes)');
      out.push('ESQUEMA: ' + JSON.stringify(shape(nom.json, 0)));
      out.push('INICIO: ' + nom.text.slice(0, 12000));
      var par = await get('/nomenclator/getPartidosColorAgrup');
      out.push('\\n== getPartidosColorAgrup ' + par.status + ' (' + par.text.length + ' bytes)');
      out.push('ESQUEMA: ' + JSON.stringify(shape(par.json, 0)));
      out.push('INICIO: ' + par.text.slice(0, 8000));
      // Busca identificadores de ámbito en el nomenclátor
      var ids = [];
      (function walk(v, d){
        if (d > 6 || ids.length > 6 || !v || typeof v !== 'object') return;
        if (!Array.isArray(v)) {
          ['scopeId','id','codigo','code','idAmbito'].forEach(function(k){ if (v[k] != null && ids.indexOf(String(v[k])) < 0 && ids.length < 6) ids.push(String(v[k])); });
        }
        (Array.isArray(v) ? v.slice(0, 3) : Object.keys(v).map(function(k){ return v[k]; })).forEach(function(c){ walk(c, d + 1); });
      })(nom.json, 0);
      if (ids.indexOf('0') < 0) ids.unshift('0');
      out.push('\\n== IDS candidatos: ' + ids.join(', '));
      var tries = 0;
      for (var a = 0; a < Math.min(ids.length, 3); a++) {
        for (var ec of [2, 3, 1]) {
          for (var mo of [0, 1]) {
            for (var ord of [0, 1]) {
              if (tries++ > 30) break;
              var path = '/scope/data/getScopeData/' + encodeURIComponent(ids[a]) + '/' + ord + '/' + ec + '/' + mo + '/0';
              var r = await get(path);
              out.push('-- ' + path + ' → ' + r.status + ' ' + r.text.length + 'b ' + r.text.slice(0, r.status === 200 ? 4000 : 300).replace(/\\s+/g, ' '));
            }
          }
        }
      }
      send('discovery://probe', 200, 'text/plain', out.join('\\n'));
      return tries;
    })();
    """

    weak var webView: WKWebView?
    @Published var analyzing = false

    func analyzeCode() {
        guard let wv = webView else { return }
        analyzing = true
        wv.callAsyncJavaScript(Self.discovery, arguments: [:], in: nil, in: .page) { [weak self] _ in
            wv.callAsyncJavaScript(Self.probe, arguments: [:], in: nil, in: .page) { _ in
                Task { @MainActor in self?.analyzing = false }
            }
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
            } else if url.contains("google") || url.contains("/locales/") {
                continue
            } else if r.looksLikeData {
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
                            Button(model.analyzing ? "Analizando código…" : "Analizar código y probar el backend") {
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
