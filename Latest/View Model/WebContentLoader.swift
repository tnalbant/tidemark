//
//  WebContentLoader.swift
//  Latest
//
//  Created by Max Langer on 26.09.23.
//  Copyright © 2023 Max Langer. All rights reserved.
//

import WebKit

/// Object that loads websites for given URLs and returns their content as HTML.
class WebContentLoader: NSObject {
	
	/// Loads contents for the given URL.
	///
	/// The update handler may be called multiple times, if contents change. The caller is responsible for determining whether updates are still relevant.
	/// If a page delivered no content within the timeout, the update handler receives a failure, so the caller never waits forever.
	func load(from url: URL, timeout: TimeInterval = WebContentLoader.loadTimeout, contentUpdateHandler: @escaping(Result<String, Error>) -> Void) {
		guard Self.isAllowedPageURL(url) else {
			contentUpdateHandler(.failure(URLError(.unsupportedURL)))
			return
		}

		timeoutWorkItem?.cancel()
		loadGeneration += 1
		let generation = loadGeneration

		currentUpdateHandler = contentUpdateHandler
		currentURL = url
		hasDeliveredContent = false
		currentNavigation = webView.load(URLRequest(url: url, cachePolicy: .useProtocolCachePolicy, timeoutInterval: timeout))

		let timeoutWorkItem = DispatchWorkItem { [weak self] in
			guard let self, generation == self.loadGeneration, !self.hasDeliveredContent else { return }
			self.webView.stopLoading()
			self.fail(with: URLError(.timedOut))
		}
		self.timeoutWorkItem = timeoutWorkItem
		DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: timeoutWorkItem)
	}

	/// How long a page may take until it delivers content.
	static let loadTimeout: TimeInterval = 20

	/// Whether the page may be loaded as release notes. Only web pages are allowed.
	static func isAllowedPageURL(_ url: URL?) -> Bool {
		guard let scheme = url?.scheme?.lowercased() else { return false }
		return scheme == "http" || scheme == "https"
	}


	// MARK: - Accessors
	
	/// The web view actually loading the web contents.
	///
	/// Required for some websites that use scripts to populate the sites contents.
	private lazy var webView: WKWebView = {
		let config = WKWebViewConfiguration()
		
		// Release notes are only read, so nothing (cookies, local storage, cache) is kept on disk.
		config.websiteDataStore = .nonPersistent()

		// Setup observation script. Pages that keep changing are reported at most four times a second.
		let source = """
			let latestUpdateTimer = null;
			let observer = new MutationObserver(function(mutations) {
				if (latestUpdateTimer !== null) return;
				latestUpdateTimer = setTimeout(function() {
					latestUpdateTimer = null;
					window.webkit.messageHandlers.updateHandler.postMessage("contentsUpdated");
				}, 250);
			});
			
			observer.observe(document, { childList: true, subtree: true });
		"""
		
		let script = WKUserScript(source: source, injectionTime: .atDocumentEnd, forMainFrameOnly: false)
		config.userContentController.addUserScript(script)
		config.userContentController.add(self, name: "updateHandler")
		
		// Setup web view
		let webView = WKWebView(frame: .zero, configuration: config)
		webView.navigationDelegate = self
		
		// Ensure the web view renders with full performance
		if #available(macOS 14.0, *) {
			webView.configuration.preferences.inactiveSchedulingPolicy = .none
		}
		
		return webView
	}()
	
	/// The current navigation object.
	private var currentNavigation: WKNavigation?

	/// The URL associated with the current navigation.
	private var currentURL: URL?
	
	/// The current update handler.
	private var currentUpdateHandler: ((Result<String, Error>) -> Void)?

	/// Counts loads, so results of an earlier page are not delivered for a later one.
	private var loadGeneration = 0

	/// Whether the current page delivered content.
	private var hasDeliveredContent = false

	/// Ends the current load with an error if no content arrives in time.
	private var timeoutWorkItem: DispatchWorkItem?
	
	
	// MARK: - Utilities
	
	/// Forwards the current page contents to the caller of the load method.
	fileprivate func notifyContentUpdate() {
		let script = Self.contentExtractionScript(for: self.currentURL)
			?? "document.documentElement.outerHTML.toString()"
		let generation = loadGeneration
		webView.evaluateJavaScript(script) { html, error in
			DispatchQueue.main.async {
				guard generation == self.loadGeneration else { return }
				if let html = html as? String, !html.isEmpty {
					self.hasDeliveredContent = true
					self.timeoutWorkItem?.cancel()
					self.currentUpdateHandler?(.success(html))
				} else if let error = error {
					self.currentUpdateHandler?(.failure(error))
				}
			}
		}
	}

	/// Reports that the current page could not be loaded. Pages that already delivered content keep it.
	fileprivate func fail(with error: Error) {
		guard !hasDeliveredContent else { return }
		timeoutWorkItem?.cancel()
		let handler = currentUpdateHandler
		currentUpdateHandler = nil
		handler?(.failure(error))
	}

	/// Returns a DOM extraction script for pages whose release notes live inside a main region.
	///
	/// Cursor's changelog is a full product website. Returning the whole document exposes its
	/// navigation and marketing chrome as if it were release notes, so only the main content is
	/// forwarded to the renderer.
	static func contentExtractionScript(for url: URL?) -> String? {
		guard Self.usesMainContentExtraction(for: url) else { return nil }

		return """
		(() => {
			const main = document.querySelector('main#main') || document.querySelector('main');
			if (!main) return document.documentElement.outerHTML.toString();

			const content = main.cloneNode(true);
			content.querySelectorAll('script, style, nav, aside, button, form, svg, [role="navigation"]').forEach(node => node.remove());
			content.querySelectorAll('a').forEach(node => {
				const href = node.getAttribute('href') || '';
				const text = (node.textContent || '').trim();
				if (href.startsWith('#') || text == '#') node.remove();
			});
			content.querySelectorAll('*').forEach(node => {
				node.removeAttribute('id');
				node.removeAttribute('class');
			});

			return '<!doctype html><html><head><meta charset="utf-8"><style>'
				+ 'body{font-family:-apple-system,BlinkMacSystemFont,sans-serif;line-height:1.5;}'
				+ 'img{max-width:100%;height:auto;}pre{white-space:pre-wrap;}a{color:#1677ff;}'
				+ '</style></head><body>' + content.innerHTML + '</body></html>';
		})()
		"""
	}

	/// Whether the page should be reduced to its main content region.
	static func usesMainContentExtraction(for url: URL?) -> Bool {
		guard let url,
			  let host = url.host?.lowercased(),
			  host == "cursor.com" || host == "www.cursor.com" else {
			return false
		}

		return url.pathComponents.contains("changelog")
	}

}

extension WebContentLoader: WKNavigationDelegate {
	
	func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
		guard navigation == currentNavigation else { return }
		notifyContentUpdate()
	}

	func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
		guard navigation == currentNavigation, !Self.isCancellation(error) else { return }
		fail(with: error)
	}

	func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
		guard navigation == currentNavigation, !Self.isCancellation(error) else { return }
		fail(with: error)
	}

	/// Pages may not move the main frame away from the web, e.g. to a custom app scheme or a file.
	func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
		let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true
		decisionHandler(!isMainFrame || Self.isAllowedPageURL(navigationAction.request.url) ? .allow : .cancel)
	}

	/// A load replaced by a newer one reports a cancellation, which is not a failure.
	private static func isCancellation(_ error: Error) -> Bool {
		let error = error as NSError
		return error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled
	}
	
}

extension WebContentLoader: WKScriptMessageHandler {
	
	func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
		guard message.name == "updateHandler" else { return }
		notifyContentUpdate()
	}
	
}
