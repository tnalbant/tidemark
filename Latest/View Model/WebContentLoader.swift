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
	func load(from url: URL, contentUpdateHandler: @escaping(Result<String, Error>) -> Void) {
		guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
			contentUpdateHandler(.failure(URLError(.unsupportedURL)))
			return
		}

		currentUpdateHandler = contentUpdateHandler
		currentURL = url
		currentNavigation = webView.load(URLRequest(url: url))
	}


	// MARK: - Accessors
	
	/// The web view actually loading the web contents.
	///
	/// Required for some websites that use scripts to populate the sites contents.
	private lazy var webView: WKWebView = {
		let config = WKWebViewConfiguration()
		
		// Setup observation script
		let source = """
			let observer = new MutationObserver(function(mutations) {
			window.webkit.messageHandlers.updateHandler.postMessage("contentsUpdated");
			});
			
			observer.observe(document, { childList: true, subtree: true	});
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
	
	
	// MARK: - Utilities
	
	/// Forwards the current page contents to the caller of the load method.
	fileprivate func notifyContentUpdate() {
		let script = Self.contentExtractionScript(for: self.currentURL)
			?? "document.documentElement.outerHTML.toString()"
		webView.evaluateJavaScript(script) { html, error in
			DispatchQueue.main.async {
				if let html = html as? String, !html.isEmpty {
					self.currentUpdateHandler?(.success(html))
				} else if let error = error {
					self.currentUpdateHandler?(.failure(error))
				}
			}
		}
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
	
}

extension WebContentLoader: WKScriptMessageHandler {
	
	func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
		guard message.name == "updateHandler" else { return }
		notifyContentUpdate()
	}
	
}
