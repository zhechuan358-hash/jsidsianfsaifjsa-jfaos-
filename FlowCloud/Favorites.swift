import SwiftUI

struct Favorite: Identifiable, Codable, Equatable {
    enum State: String, Codable { case fetching, ready, saved, unavailable }
    var id = UUID()
    var created = Date()
    var raw: String
    var title: String
    var summary = ""
    var url: URL?
    var resolvedURL: URL?
    var image: URL?
    var author = ""
    var state: State = .saved
    var message = ""
    var source: String {
        guard let url else { return "文本" }
        return FavoriteParser.isXHS(url) ? "小红书" : (url.host ?? "网页")
    }
    var key: String { url.map(FavoriteParser.key) ?? raw }
}

enum FavoriteParser {
    static func isXHS(_ url: URL) -> Bool {
        let host = url.host?.lowercased() ?? ""
        return host == "xhslink.com" || host.hasSuffix(".xhslink.com") || host == "xiaohongshu.com" || host.hasSuffix(".xiaohongshu.com")
    }
    static func webURL(_ raw: String) -> URL? {
        guard let url = URL(string: raw), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else { return nil }
        return url
    }
    static func key(_ url: URL) -> String {
        if isXHS(url), let note = captures(#"/(?:explore|discovery/item)/([a-f0-9]{24})"#, url.path).first?.first {
            return "xhs:" + note
        }
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url.absoluteString }
        parts.fragment = nil
        parts.host = parts.host?.lowercased()
        if parts.path == "/" { parts.path = "" }
        return parts.string ?? url.absoluteString
    }
    static func input(_ raw: String) -> Favorite? {
        let text = String(raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(20_000))
        guard !text.isEmpty else { return nil }
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let match = detector?.matches(in: text, range: NSRange(text.startIndex..., in: text)).first {
            $0.url.map { webURL($0.absoluteString) != nil } ?? false
        }
        let url = match?.url
        let prefix = match.flatMap { Range($0.range, in: text) }.map { String(text[..<$0.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines) } ?? text
        return Favorite(raw: text, title: String((url == nil ? text : (prefix.isEmpty ? url?.host ?? "网页收藏" : prefix)).prefix(120)), url: url, state: url == nil ? .saved : .fetching)
    }
    static func captures(_ pattern: String, _ text: String) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { match in
            (1..<match.numberOfRanges).map { index in
                Range(match.range(at: index), in: text).map { String(text[$0]) } ?? ""
            }
        }
    }
    static func replace(_ pattern: String, in text: String, with replacement: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return text }
        return regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: replacement)
    }
    static func clean(_ text: String) -> String {
        var result = replace(#"<[^>]+>"#, in: text, with: " ")
        let entities = ["&quot;": "\"", "&#39;": "'", "&apos;": "'", "&lt;": "<", "&gt;": ">", "&nbsp;": " ", "&amp;": "&"]
        for (entity, value) in entities { result = result.replacingOccurrences(of: entity, with: value) }
        for match in captures(#"&#(x[0-9a-f]+|[0-9]+);"#, result) {
            let raw = match[0]
            let number = raw.lowercased().hasPrefix("x") ? UInt32(raw.dropFirst(), radix: 16) : UInt32(raw)
            if let number, let scalar = UnicodeScalar(number) { result = result.replacingOccurrences(of: "&#" + raw + ";", with: String(scalar)) }
        }
        return replace(#"\s+"#, in: result, with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    struct Metadata {
        var title = ""
        var summary = ""
        var author = ""
        var image: URL?
        var url: URL
        var restricted = false
    }
    static func metadata(_ html: String, url: URL) -> Metadata {
        var result = Metadata(url: url)
        if isXHS(url), url.path.lowercased().contains("login") {
            result.restricted = true
            if let target = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "redirectPath" })?.value,
               let original = webURL(target) { result.url = original }
            return result
        }
        var values: [String: String] = [:]
        for tag in captures(#"(<meta\s[^>]*>)"#, html) {
            var attrs: [String: String] = [:]
            for pair in captures(#"([\w:-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))"#, tag[0]) {
                attrs[pair[0].lowercased()] = pair.dropFirst().first(where: { !$0.isEmpty }) ?? ""
            }
            if let name = attrs["property"] ?? attrs["name"], let content = attrs["content"] { values[name.lowercased()] = clean(content) }
        }
        result.title = values["og:title"] ?? values["twitter:title"] ?? captures(#"<title[^>]*>(.*?)</title>"#, html).first.map { clean($0[0]) } ?? ""
        result.summary = values["og:description"] ?? values["description"] ?? values["twitter:description"] ?? ""
        result.author = values["author"] ?? values["og:article:author"] ?? ""
        if let image = values["og:image"] ?? values["twitter:image"], let absolute = URL(string: image, relativeTo: url)?.absoluteURL {
            result.image = webURL(absolute.absoluteString)
        }
        if isXHS(url), let state = captures(#"(?:window\.)?__INITIAL_STATE__\s*=\s*(\{.*?\})\s*;?\s*</script>"#, html).first?.first,
           let data = replace(#":\s*undefined\s*([,}])"#, in: state, with: ":null$1").data(using: .utf8),
           let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let note = root["note"] as? [String: Any], let details = note["noteDetailMap"] as? [String: Any] {
            let noteID = url.pathComponents.last ?? ""
            let detail = (details[noteID] as? [String: Any]) ?? (details.count == 1 ? details.values.first as? [String: Any] : nil)
            if let content = detail?["note"] as? [String: Any] {
                if let title = content["title"] as? String, !title.isEmpty { result.title = title }
                if let desc = content["desc"] as? String { result.summary = desc }
                result.author = (content["user"] as? [String: Any])?["nickname"] as? String ?? result.author
                if let images = content["imageList"] as? [[String: Any]], let image = images.first,
                   let raw = (image["urlDefault"] ?? image["urlPre"]) as? String { result.image = webURL(raw) }
            }
        }
        if result.summary.isEmpty {
            let body = replace(#"<(script|style|nav|header|footer)[^>]*>.*?</\1>"#, in: html, with: " ")
            result.summary = captures(#"<p(?:\s[^>]*)?>(.*?)</p>"#, body).map { clean($0[0]) }.filter { $0.count > 30 }.prefix(8).joined(separator: "\n\n")
        }
        result.title = String(result.title.prefix(240))
        result.summary = String(result.summary.prefix(8_000))
        return result
    }
    static func fetch(_ url: URL, imageResolver: ((String,URL)->URL?)? = nil) async throws -> Metadata {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 Version/26.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 20
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request)
        guard let response = response as? HTTPURLResponse, (200...299).contains(response.statusCode),
              let final = response.url, webURL(final.absoluteString) != nil else { throw URLError(.badServerResponse) }
        guard response.expectedContentLength <= 2_097_152 else { throw URLError(.dataLengthExceedsMaximum) }
        let type = response.mimeType?.lowercased() ?? ""
        guard type.contains("html") || type.hasPrefix("text/") else { throw URLError(.cannotDecodeContentData) }
        var data = Data()
        for try await byte in bytes {
            try Task.checkCancellation()
            guard data.count < 2_097_152 else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        guard let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else { throw URLError(.cannotDecodeContentData) }
        var result=metadata(html,url:final)
        if let image=imageResolver?(html,final) {result.image=image}
        return result
    }
}

@MainActor final class FavoriteStore: ObservableObject {
    @Published private(set) var items: [Favorite] = []
    @Published var feedback = ""
    var onAdd: ((Favorite) -> Void)?
    private let file: URL
    private var tasks: [UUID: Task<Void, Never>] = [:]
    init(file: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/FlowCloud/favorites.json")) {
        self.file = file
        if let data = try? Data(contentsOf: file) {
            do {
                items = try JSONDecoder().decode([Favorite].self, from: data)
                for index in items.indices where items[index].state == .fetching {
                    items[index].state = .unavailable
                    items[index].message = "抓取中断，可重试"
                }
            } catch { feedback = "收藏文件无法读取，原文件已保留" }
        }
    }
    @discardableResult func save() -> Bool {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(items).write(to: file, options: .atomic)
            return true
        } catch { feedback = "保存失败，请检查本机存储权限"; return false }
    }
    @discardableResult func add(_ raw: String, fetch: Bool = true) -> UUID? {
        guard let item = FavoriteParser.input(raw) else { feedback = "先粘贴链接或要收藏的内容"; return nil }
        return insert(item, fetch: fetch)
    }
    @discardableResult func add(_ capture: BrowserCapture) -> UUID? {
        guard capture.valid, let url = FavoriteParser.webURL(capture.url) else { feedback = "网页链接无法识别"; return nil }
        let item = Favorite(raw: capture.url, title: capture.title.isEmpty ? (url.host ?? "网页") : capture.title,
                            summary: capture.summary, url: url, author: capture.author, state: .saved)
        return insert(item, fetch: false, captured: true)
    }
    private func insert(_ item: Favorite, fetch: Bool, captured: Bool = false) -> UUID? {
        if let index = items.firstIndex(where: { $0.key == item.key || $0.resolvedURL.map(FavoriteParser.key) == item.key }) {
            let existing = items[index]
            if captured {
                items[index].title = item.title
                if !item.summary.isEmpty { items[index].summary = item.summary }
                if !item.author.isEmpty { items[index].author = item.author }
                items[index].state = .saved
                items[index].message = ""
                if items[index] != existing && !save() { items[index] = existing; return nil }
                tasks[existing.id]?.cancel()
                tasks[existing.id] = nil
            }
            feedback = "这条内容已收藏"
            onAdd?(items[index])
            return existing.id
        }
        guard items.count < 200 else { feedback = "收藏已满，请先移除一条"; return nil }
        items.insert(item, at: 0)
        guard save() else { items.removeAll { $0.id == item.id }; return nil }
        feedback = "已收藏"
        onAdd?(item)
        if fetch { refresh(item.id) }
        return item.id
    }
    func remove(_ id: UUID) {
        tasks[id]?.cancel()
        tasks[id] = nil
        let previous = items
        items.removeAll { $0.id == id }
        if !save() { items = previous }
    }
    func clear() {
        tasks.values.forEach { $0.cancel() }; tasks.removeAll()
        let previous=items;items.removeAll()
        if !save() {items=previous}
    }
    func refresh(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }), let url = items[index].url, tasks[id] == nil else { return }
        items[index].state = .fetching
        items[index].message = ""
        tasks[id] = Task { [weak self] in
            do {
                let result = try await FavoriteParser.fetch(url)
                guard !Task.isCancelled, let self, let index = self.items.firstIndex(where: { $0.id == id }) else { return }
                if !result.title.isEmpty { self.items[index].title = result.title }
                self.items[index].summary = result.summary
                self.items[index].author = result.author
                self.items[index].image = result.image
                self.items[index].resolvedURL = result.url
                let useful = !result.title.isEmpty || !result.summary.isEmpty
                self.items[index].state = useful && !result.restricted ? .ready : .unavailable
                self.items[index].message = result.restricted ? "需登录后查看，分享原文已保留" : (useful ? "" : "网页未提供内容，原链接已保留")
                self.tasks[id] = nil
                self.save()
            } catch {
                guard !Task.isCancelled, let self, let index = self.items.firstIndex(where: { $0.id == id }) else { return }
                self.items[index].state = .unavailable
                self.items[index].message = "暂未抓取成功，原内容已保留"
                self.tasks[id] = nil
                self.save()
            }
        }
    }
}

struct FavoritesView: View {
    @ObservedObject var store: FavoriteStore
    @Binding var interacting: Bool
    var requestKeyboard: () -> Void = {}
    var owner: NSWindow?
    var query=""
    @FocusState private var editing: Bool
    @State private var draft = ""
    @State private var selection: UUID?
    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
    private func add() {
        if store.add(draft) != nil { draft = "" }
    }
    private var visible:[Favorite] {store.items.filter{query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) || $0.summary.localizedCaseInsensitiveContains(query)}}
    private func open(_ item: Favorite) {
        guard let url = item.url else { selection = item.id; return }
        guard NSWorkspace.shared.open(url) else { store.feedback = "无法打开链接，请重试"; return }
        editing = false
        interacting = false
        fold()
    }
    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                TextField("链接或内容", text: $draft).textFieldStyle(.plain)
                    .font(.system(size: 12)).focused($editing).onSubmit(add).accessibilityLabel("收藏内容")
                    .simultaneousGesture(TapGesture().onEnded { requestKeyboard(); editing = true })
                Button {
                    if let value=NSPasteboard.general.string(forType:.string) {_ = store.add(value)}
                    else {store.feedback="剪贴板没有内容"}
                } label:{Image(systemName:"doc.on.clipboard").font(PanelIcon.action).frame(width:26,height:26)}
                    .buttonStyle(QuietButton()).help("收藏剪贴板内容").accessibilityLabel("收藏剪贴板内容")
                Button(action: add) { Image(systemName: "plus").font(PanelIcon.action).frame(width: 26, height: 26) }
                    .buttonStyle(QuietButton(filled: true)).help("添加收藏").accessibilityLabel("添加收藏")
            }.padding(.leading, 12).padding(.trailing, 6).frame(height: 38)
                .modifier(PanelCardSurface(selected:editing,radius:19))
            if store.items.isEmpty {
                PanelEmptyState(title:"还没有收藏",symbol:"bookmark",height:76)
            } else if visible.isEmpty {
                PanelEmptyState(title:"没有匹配的收藏",height:CGFloat(min(3,store.items.count))*78-6)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(visible) { item in
                            ZStack(alignment: .trailing) {
                                Button { open(item) } label: { card(item) }.buttonStyle(PanelCardButtonStyle(selected:selection==item.id))
                                    .accessibilityHint(item.url == nil ? "查看收藏内容" : "打开原网页")
                                    .popover(isPresented: Binding(get: { selection == item.id }, set: { if !$0 { selection = nil } })) { detail(item.id) }
                                    .contextMenu {
                                        Button("查看详情") { selection = item.id }
                                        if let url = item.url {
                                            Button("打开原内容") { NSWorkspace.shared.open(url) }
                                            Button("重新抓取") { store.refresh(item.id) }.disabled(item.state == .fetching)
                                            Button("转存图片到审美") {
                                                aestheticStore.add(url: url, image: item.image, title: item.title, author: item.author)
                                            }
                                        }
                                        Button("复制原内容") { copy(item.raw) }
                                        Button("移除收藏") { store.remove(item.id) }
                                    }
                                Button { store.remove(item.id) } label: {
                                    RemovalGlyph(width:28,height:32)
                                }.buttonStyle(QuietButton()).padding(.trailing, 6)
                                    .help("移除这条收藏").accessibilityLabel("移除收藏：" + item.title)
                            }
                        }
                    }
                }.frame(height: CGFloat(min(3, store.items.count)) * 78 - 6).scrollBounceBehavior(.basedOnSize).thinScrollBar()
            }
            if !store.feedback.isEmpty && store.feedback != "已收藏" {
                Text(store.feedback).font(.system(size:11)).foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,12)
            }
            if !store.items.isEmpty {
                HStack {Text("\(store.items.count) 项");Spacer();Button("全部清除",action:store.clear).buttonStyle(QuietButton())}
                    .font(.system(size:11)).foregroundStyle(.secondary).padding(.horizontal,12)
            }
        }
        .onAppear { requestKeyboard(); editing = true; interacting = true }
        .onChange(of: editing) { interacting = editing || selection != nil }
        .onChange(of: selection) { interacting = editing || selection != nil }
        .onDisappear { interacting = false }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { notice in
            guard let window = notice.object as? NSWindow, window === owner else { return }
            editing = false
            interacting = selection != nil
        }
        .onExitCommand { editing = false; selection = nil; interacting = false; fold() }
    }
    private func card(_ item: Favorite) -> some View {
        HStack(spacing:8) {
            ZStack {
                RoundedRectangle(cornerRadius:PanelGeometry.imageRadius).fill(Color.primary.opacity(0.07))
                if let image = item.image {
                    AsyncImage(url: image) { phase in
                        if let image = phase.image { image.resizable().scaledToFill() }
                        else { Image(systemName:"link").font(.system(size:20)).foregroundStyle(.secondary) }
                    }
                } else { Image(systemName:item.url == nil ? "text.alignleft":(item.source == "小红书" ? "bookmark.fill":"link")).font(.system(size:20)).foregroundStyle(.secondary) }
            }.frame(width:46,height:46).clipShape(RoundedRectangle(cornerRadius:PanelGeometry.imageRadius))
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title).font(RowTypography.title).lineLimit(1).truncationMode(.middle)
                Text(item.state == .fetching ? "正在抓取内容…" : (!item.message.isEmpty ? item.message : (!item.summary.isEmpty ? item.summary : item.raw)))
                    .font(RowTypography.caption).foregroundStyle(PanelTone.body).lineLimit(1)
                HStack(spacing: 5) {
                    Text(item.source)
                    if !item.author.isEmpty { Text("· " + item.author).lineLimit(1) }
                    Spacer(minLength: 0)
                }.font(RowTypography.detail).foregroundStyle(PanelTone.detail)
            }.frame(maxWidth:.infinity,alignment:.leading)
            Group {
                if item.state == .fetching {ProgressView().controlSize(.mini).scaleEffect(0.7)}
                else {Image(systemName:item.state == .unavailable ? "arrow.clockwise":"bookmark.fill").font(PanelIcon.action).foregroundStyle(.secondary)}
            }.frame(width:24,height:28)
        }.padding(.horizontal,12).padding(.trailing,28).frame(height:72).frame(maxWidth:.infinity,alignment:.leading)
            .contentShape(RoundedRectangle(cornerRadius:PanelGeometry.cardRadius,style:.continuous))
    }
    @ViewBuilder private func detail(_ id: UUID) -> some View {
        if let item = store.items.first(where: { $0.id == id }) {
            VStack(alignment: .leading, spacing: 12) {
                Text(item.title).font(.system(size: 15, weight: .semibold)).textSelection(.enabled)
                Text(item.source + (item.author.isEmpty ? "" : " · " + item.author)).font(.caption).foregroundStyle(.secondary)
                ScrollView {
                    Text(item.summary.isEmpty ? item.raw : item.summary).font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                }.frame(maxHeight: 240).thinScrollBar()
                if !item.message.isEmpty { Text(item.message).font(.caption).foregroundStyle(.secondary) }
                HStack {
                    Button("复制内容") { copy(item.summary.isEmpty ? item.raw : item.title + "\n\n" + item.summary) }
                    Spacer()
                    if let url = item.url {
                        Button("重新抓取") { store.refresh(id) }.disabled(item.state == .fetching)
                        Button("打开原文") { NSWorkspace.shared.open(url) }
                    }
                }.font(.system(size: 12))
            }.padding(20).frame(width: 340)
        }
    }
}
