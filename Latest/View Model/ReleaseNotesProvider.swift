//
//  ReleaseNotesProvider.swift
//  Latest
//
//  Created by Max Langer on 04.03.22.
//  Copyright © 2022 Max Langer. All rights reserved.
//

/// Handles release notes conversion and loading.
///
/// The object provides release notes in a uniform representation and caches remote contents for faster access.
class ReleaseNotesProvider {
	
	/// The return value, containing either the desired release notes, or an error if unavailable.
	typealias ReleaseNotes = Result<NSAttributedString, Error>
	
	/// Initializes the provider.
	init() {
		self.cache = NSCache()
	}
	
	/// Tracks the currently requested app.
	///
	/// Used to suppress completion calls from older requests.
	private var currentApp: App?
	
	/// Provides release notes for the given app.
	func releaseNotes(for app: App, with completion: @escaping (ReleaseNotes) -> Void) {
		currentApp = app
		
		if let releaseNotes = self.cache.object(forKey: app.releaseNotesCacheKey as NSString) {
			completion(.success(releaseNotes))
			return
		}

		self.loadReleaseNotes(for: app) { releaseNotes in
			if case .success(let text) = releaseNotes {
				self.cache.setObject(text, forKey: app.releaseNotesCacheKey as NSString)
			}
			
			/// Release notes may be returned late or updated while another app was already requested. Don't forward this update, just cache in case of success.
			guard self.currentApp == app else { return }
			
			completion(releaseNotes)
		}
	}
	
	
	// MARK: - Release Notes Handling
	
	/// The cache for release notes content.
	///
	/// Keyed by app and versions rather than the `App` object, which is replaced on every data change.
	/// All content is cached, since any given release notes object requires some sort of modification.
	private var cache: NSCache<NSString, NSAttributedString>
	
	/// Object loading HTML content for any given URL.
	private lazy var webContentLoader = WebContentLoader()
	
	private func loadReleaseNotes(for app: App, with completion: @escaping (ReleaseNotes) -> Void) {
		if let releaseNotes = app.releaseNotes {
			switch releaseNotes {
				case .html(let html):
					self.setGenericChangelog(false, for: app)
					completion(self.releaseNotes(from: html, baseURL: nil))
				case .url(let url):
					let genericApp = Self.isGenericChangelogURL(url) ? app : nil
					self.releaseNotes(from: url, matching: app.remoteVersion?.versionNumber, for: app, genericApp: genericApp, with: completion)
				case .encoded(let data):
					self.setGenericChangelog(false, for: app)
					completion(self.releaseNotes(from: data))
			}
		} else if let error = app.error {
			completion(.failure(error))
		} else {
			completion(.failure(LatestError.releaseNotesUnavailable))
		}
	}
	
	
	/// Fetches release notes from the given URL.
	private func releaseNotes(from url: URL, matching version: String?, for app: App, genericApp: App?, with completion: @escaping (ReleaseNotes) -> Void) {
		webContentLoader.load(from: url) { result in
			switch result {
			case .success(let content):
				// GitHub renders its release pages with JavaScript, so the page itself only contains
				// navigation chrome. The Atom feed carries the notes as HTML instead.
				if let feed = AtomFeed.html(from: content, matching: version) {
					self.setGenericChangelog(false, for: app)
					completion(self.releaseNotes(from: feed, baseURL: url))
				} else {
					// Only here the generic header is added, which is what the badge in the UI stands for.
					self.setGenericChangelog(genericApp != nil, for: app)
					let content = ReleaseNotesPage.mainContent(of: content)
					let rendered = genericApp.map { Self.genericChangelogHeader(appName: $0.name, version: version) + content } ?? content
					completion(self.releaseNotes(from: rendered, baseURL: url))
				}
			case .failure(let error):
				completion(.failure(error))
			}
		}
	}

	/// The apps whose cached notes carry the generic changelog header.
	private var genericChangelogApps = Set<App.Bundle.Identifier>()
	private let genericChangelogLock = NSLock()

	/// Whether the notes shown for the app are a generic changelog (the header was added), as
	/// opposed to notes written for one version.
	func isGenericChangelog(for app: App) -> Bool {
		genericChangelogLock.lock()
		defer { genericChangelogLock.unlock() }
		return genericChangelogApps.contains(app.identifier)
	}

	/// Records whether the notes of the given app are a generic changelog.
	func setGenericChangelog(_ isGeneric: Bool, for app: App) {
		genericChangelogLock.lock()
		defer { genericChangelogLock.unlock() }
		if isGeneric {
			genericChangelogApps.insert(app.identifier)
		} else {
			genericChangelogApps.remove(app.identifier)
		}
	}

	/// Rolling changelog URLs are useful content, but they are not necessarily tied to the
	/// selected version. Label that distinction instead of presenting the page as version notes.
	static func isGenericChangelogURL(_ url: URL) -> Bool {
		let name = url.lastPathComponent.lowercased()
		return ["changelog", "updates", "releases", "release-notes", "releasenotes"].contains(name)
	}

	private static func genericChangelogHeader(appName: String, version: String?) -> String {
		let titleFormat = NSLocalizedString("GenericChangelogTitle", value: "%@ changelog", comment: "Heading shown above a vendor's general changelog. The placeholder is the app name.")
		let detail: String
		if let version {
			let format = NSLocalizedString("GenericChangelogSelectedVersion", value: "This is a general changelog and may not be specific to the selected version (%@).", comment: "Notice shown when release notes come from a rolling changelog. The placeholder is the selected version.")
			detail = String.localizedStringWithFormat(format, version)
		} else {
			detail = NSLocalizedString("GenericChangelogVersionNotice", value: "This is a general changelog and may not be specific to the selected version.", comment: "Notice shown when release notes come from a rolling changelog rather than a version-specific page.")
		}
		let escapedTitle = Self.escapeHTML(String.localizedStringWithFormat(titleFormat, appName))
		let escapedDetail = Self.escapeHTML(detail)
		return "<h2>\(escapedTitle)</h2><p><i>\(escapedDetail)</i></p><hr>"
	}

	private static func escapeHTML(_ string: String) -> String {
		string
			.replacingOccurrences(of: "&", with: "&amp;")
			.replacingOccurrences(of: "<", with: "&lt;")
			.replacingOccurrences(of: ">", with: "&gt;")
			.replacingOccurrences(of: "\"", with: "&quot;")
			.replacingOccurrences(of: "'", with: "&#39;")
	}
	
	
	/// Returns rich text from the given HTML string.
	private func releaseNotes(from html: String, baseURL: URL?) -> ReleaseNotes {
		// Release notes come from feeds and web pages Tidemark does not control. The HTML importer
		// loads images and style sheets on its own, so strip everything that would make a request.
		guard let data = ReleaseNotesSanitizer.sanitizedHTML(html, baseURL: baseURL).data(using: .utf16) else {
			return .failure(LatestError.releaseNotesUnavailable)
		}
		
		if let baseURL, let string = NSAttributedString(html: data, baseURL: baseURL, documentAttributes: nil) {
			return .success(string)
		}
		
		guard let string = NSAttributedString(html: data, documentAttributes: nil) else {
			return .failure(LatestError.releaseNotesUnavailable)
		}
		
		return .success(string)
	}

	/// Extracts release notes from the given data.
	private func releaseNotes(from data: Data) -> ReleaseNotes {
		// Same reason as above: strip anything the HTML importer would load by itself.
		let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
		let data = Data(ReleaseNotesSanitizer.sanitizedHTML(text).utf8)
		var options : [NSAttributedString.DocumentReadingOptionKey: Any] = [
			.documentType: NSAttributedString.DocumentType.html,
			.characterEncoding: String.Encoding.utf8.rawValue
		]
		
		var string: NSAttributedString
		do {
			string = try NSAttributedString(data: data, options: options, documentAttributes: nil)
		} catch let error {
			return .failure(error)
		}

		// Having only one line means that the text was no HTML but plain text. Therefore we instantiate the attributed string as plain text again.
		// The initialization with HTML enabled removes all new lines
		// If anyone has a better idea for checking if the data is valid HTML or plain text, feel free to fix.
		if string.string.split(separator: "\n").count == 1 {
			options[.documentType] = NSAttributedString.DocumentType.plain
			
			do {
				string = try NSAttributedString(data: data, options: options, documentAttributes: nil)
			} catch let error {
				return .failure(error)
			}
		}
		
		return .success(string)
	}
	
}

// MARK: - Atom feeds

/// Converts the entries of an Atom feed into the HTML used for release notes.
///
/// GitHub renders its release pages with JavaScript, so the page itself only yields navigation
/// chrome. The feed contains the same notes as HTML, which renders cleanly.
enum AtomFeed {
	
	/// Returns HTML built from the entries of the feed, or nil if there is nothing to show.
	///
	/// Only entries whose title contains the given version are used, so an app that shows an older
	/// update does not display the notes of a newer release.
	static func html(from content: String, matching version: String?) -> String? {
		guard content.contains("<feed"), content.contains("<entry") else { return nil }
		guard let data = content.data(using: .utf8) else { return nil }
		
		let parser = XMLParser(data: data)
		let delegate = FeedParser()
		parser.delegate = delegate
		
		guard parser.parse(), !delegate.entries.isEmpty else { return nil }
		
		let entries: [Entry]
		if let version, !version.isEmpty {
			entries = delegate.entries.filter({ $0.title.contains(version) })
		} else {
			entries = delegate.entries
		}
		
		guard !entries.isEmpty else { return nil }
		
		let dateFormatter = DateFormatter()
		dateFormatter.dateStyle = .medium
		dateFormatter.timeStyle = .none
		
		return entries.prefix(3).map { entry in
			let date = ISO8601DateFormatter().date(from: entry.updated).map({ dateFormatter.string(from: $0) }) ?? ""
			return "<h3>\(entry.title)</h3><p><i>\(date)</i></p>\(entry.content)"
		}.joined(separator: "<hr>")
	}
	
	/// One entry of the feed.
	private struct Entry {
		var title = ""
		var updated = ""
		var content = ""
	}
	
	/// Collects the entries of a feed.
	private final class FeedParser: NSObject, XMLParserDelegate {
		
		private(set) var entries: [Entry] = []
		private var current: Entry?
		private var buffer = ""
		private var capturedKey: String?
		
		func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
			switch elementName {
			case "entry":
				self.current = Entry()
			case "title", "updated", "content":
				guard self.current != nil, self.capturedKey == nil else { return }
				self.capturedKey = elementName
				self.buffer = ""
			default:
				break
			}
		}
		
		func parser(_ parser: XMLParser, foundCharacters string: String) {
			guard self.capturedKey != nil else { return }
			self.buffer += string
		}
		
		func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
			guard self.capturedKey != nil, let string = String(data: CDATABlock, encoding: .utf8) else { return }
			self.buffer += string
		}
		
		func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
			if elementName == "entry" {
				if let entry = self.current {
					self.entries.append(entry)
				}
				self.current = nil
				return
			}
			
			guard let key = self.capturedKey, key == elementName, var entry = self.current else { return }
			switch key {
			case "title": entry.title = self.buffer
			case "updated": entry.updated = self.buffer
			case "content": entry.content = self.buffer
			default: break
			}
			
			self.current = entry
			self.capturedKey = nil
			self.buffer = ""
		}
		
	}
	
}

// MARK: - Sanitizing

/// Picks the article out of a whole web page used as release notes.
///
/// A vendor's changelog page carries the site around the notes: menus, a list of every release,
/// cookie notices and the footer. Only the main content is worth showing.
enum ReleaseNotesPage {

	/// Elements around the article that are removed together with their content.
	private static let chromePattern = try! NSRegularExpression(pattern: "<(nav|header|footer|aside|form|dialog)\\b[^>]*>.*?</\\1\\s*>", options: [.caseInsensitive, .dotMatchesLineSeparators])

	/// The main content of the given page, or the input unchanged if it is not a whole page.
	static func mainContent(of html: String) -> String {
		// Notes written as a fragment (feeds, release bodies) are used as they are.
		guard html.range(of: "<body", options: .caseInsensitive) != nil else { return html }

		let content = innermostElement(named: "main", in: html)
			?? innermostElement(named: "article", in: html)
			?? innermostElement(named: "body", in: html)
			?? html
		let range = NSRange(content.startIndex..., in: content)
		return chromePattern.stringByReplacingMatches(in: content, range: range, withTemplate: "")
	}

	/// The content of the first element with the given name that has no element of the same name inside.
	///
	/// Sites nest a reading area inside a page-wide `main`; the inner one holds only the notes.
	private static func innermostElement(named name: String, in html: String) -> String? {
		guard let close = tagStart("</\(name)", in: html[...], backwards: false) else { return nil }
		let before = html[..<close.lowerBound]
		guard let open = tagStart("<\(name)", in: before, backwards: true),
			  let tagEnd = before[open.upperBound...].firstIndex(of: ">") else { return nil }
		return String(before[before.index(after: tagEnd)...])
	}

	/// The first (or last) occurrence of the tag start whose name ends there, so `<main` does not match `<mainframe`.
	private static func tagStart(_ prefix: String, in html: Substring, backwards: Bool) -> Range<String.Index>? {
		var bounds = html.startIndex..<html.endIndex
		while let found = html.range(of: prefix, options: backwards ? [.caseInsensitive, .backwards] : .caseInsensitive, range: bounds) {
			if let next = html[found.upperBound...].first, next == ">" || next.isWhitespace || next == "/" {
				return found
			}
			bounds = backwards ? html.startIndex..<found.lowerBound : found.upperBound..<html.endIndex
		}
		return nil
	}
}

/// Makes release notes from untrusted sources safe to show.
///
/// Release notes come from app feeds and web pages that Tidemark does not control. The HTML
/// importer of `NSAttributedString` fetches images, style sheets and frames on its own as soon as
/// the notes are shown. Only images from secure web addresses are kept (screenshots are part of
/// many notes); everything else that would load something is removed. Links are kept, but only
/// web and mail links stay clickable.
enum ReleaseNotesSanitizer {

	/// Elements removed together with their content.
	private static let pairedElements = "script|style|iframe|frame|frameset|object|video|audio|svg|math|template|noscript|canvas|map"

	/// Elements that load something or point the importer elsewhere. Removed wherever they appear.
	/// Images are handled separately, see `imagePattern`.
	private static let loadingElements = "image|picture|source|track|link|meta|base|embed|input|applet|param|" + pairedElements

	/// Attributes that load something, or carry styles that can (`url(...)`).
	private static let loadingAttributes = "src|srcset|lowsrc|dynsrc|poster|background|style|data|codebase|formaction|xlink:href"

	private static let pairedPattern = try! NSRegularExpression(pattern: "<(\(pairedElements))\\b[^>]*>.*?</\\1\\s*>", options: [.caseInsensitive, .dotMatchesLineSeparators])
	private static let elementPattern = try! NSRegularExpression(pattern: "</?(?:\(loadingElements))\\b[^>]*>", options: [.caseInsensitive])
	private static let attributePattern = try! NSRegularExpression(pattern: "\\s(?:\(loadingAttributes))\\s*=\\s*(?:\"[^\"]*\"|'[^']*'|[^\\s>]+)", options: [.caseInsensitive])
	private static let imagePattern = try! NSRegularExpression(pattern: "<img\\b[^>]*>", options: [.caseInsensitive])
	private static let imageSourcePattern = try! NSRegularExpression(pattern: "\\ssrc\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))", options: [.caseInsensitive])

	/// Marks a kept image while the other patterns run, so they cannot strip its address.
	/// Private-use characters, removed from the input first so they cannot be faked.
	private static let markerStart = "\u{E000}", markerEnd = "\u{E001}"

	/// Returns the HTML with only secure images left as something that loads when it is rendered.
	///
	/// - parameter baseURL: The address the HTML came from, used to resolve relative image paths.
	static func sanitizedHTML(_ html: String, baseURL: URL? = nil) -> String {
		var result = html.replacingOccurrences(of: markerStart, with: "").replacingOccurrences(of: markerEnd, with: "")
		result = replace(pairedPattern, in: result)

		// Keep each image as a bare `<img src>` with a secure address, or drop it.
		var images = [String]()
		result = replaceMatches(of: imagePattern, in: result) { tag in
			guard let source = imageSource(in: tag, baseURL: baseURL) else { return "" }
			images.append("<img src=\"\(source)\">")
			return markerStart + String(images.count - 1) + markerEnd
		}

		result = replace(elementPattern, in: result)
		result = replace(attributePattern, in: result)

		for (index, image) in images.enumerated() {
			result = result.replacingOccurrences(of: markerStart + String(index) + markerEnd, with: image)
		}
		// Pages put links side by side and leave the space between them to a style sheet, which is gone here.
		return result.replacingOccurrences(of: "</a>(?=<a\\s)", with: "</a> · ", options: [.regularExpression, .caseInsensitive])
	}

	/// The secure absolute address of an image tag, or nil if it has none.
	private static func imageSource(in tag: String, baseURL: URL?) -> String? {
		let range = NSRange(tag.startIndex..., in: tag)
		guard let match = imageSourcePattern.firstMatch(in: tag, range: range) else { return nil }
		let value = (1...3).lazy
			.compactMap { Range(match.range(at: $0), in: tag).map { String(tag[$0]) } }
			.first ?? ""
		let address = value.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "&amp;", with: "&")
		guard let url = URL(string: address, relativeTo: baseURL)?.absoluteURL,
			  url.scheme?.lowercased() == "https", url.host?.isEmpty == false else { return nil }
		let string = url.absoluteString
		guard !string.contains("\""), !string.contains("<"), !string.contains(">") else { return nil }
		return string.replacingOccurrences(of: "&", with: "&amp;")
	}

	private static func replace(_ pattern: NSRegularExpression, in string: String) -> String {
		pattern.stringByReplacingMatches(in: string, range: NSRange(string.startIndex..., in: string), withTemplate: "")
	}

	private static func replaceMatches(of pattern: NSRegularExpression, in string: String, with transform: (String) -> String) -> String {
		var result = ""
		var position = string.startIndex
		for match in pattern.matches(in: string, range: NSRange(string.startIndex..., in: string)) {
			guard let range = Range(match.range, in: string) else { continue }
			result += string[position..<range.lowerBound]
			result += transform(String(string[range]))
			position = range.upperBound
		}
		result += string[position...]
		return result
	}

	/// The link schemes that may be opened from release notes.
	private static let allowedLinkSchemes: Set<String> = ["https", "http", "mailto"]

	/// Whether a link from release notes may be opened. Anything else (`file:`, `ssh:`, custom app
	/// schemes) could start an action on the Mac with a single click.
	static func isAllowedLink(_ value: Any) -> Bool {
		let url: URL?
		switch value {
		case let value as URL: url = value
		case let value as String: url = URL(string: value)
		default: url = nil
		}
		guard let scheme = url?.scheme?.lowercased() else { return false }
		return allowedLinkSchemes.contains(scheme)
	}

	/// Removes links that may not be opened, leaving their text in place.
	static func removeDisallowedLinks(from string: NSMutableAttributedString) {
		let range = NSRange(location: 0, length: string.length)
		string.enumerateAttribute(.link, in: range) { value, range, _ in
			if let value, !isAllowedLink(value) {
				string.removeAttribute(.link, range: range)
			}
		}
	}

}
