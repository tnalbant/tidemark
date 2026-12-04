//
//  RedesignDetailTests.swift
//  LatestTests
//

import XCTest
@testable import Latest

private func app(_ name: String, notes: App.Update.ReleaseNotes? = nil) -> App {
	let bundle = App.Bundle(version: Version(versionNumber: "1.0", buildNumber: nil), name: name, bundleIdentifier: "com.example.detail.\(name.lowercased())", fileURL: URL(fileURLWithPath: "/Applications/\(name).app"), source: .vendor)
	let update = notes.map { App.Update(app: bundle, remoteVersion: Version(versionNumber: "2.0", buildNumber: nil), minimumOSVersion: nil, source: .vendor, date: nil, releaseNotes: $0, updateAction: .external(label: name, block: { _ in })) }
	return App(bundle: bundle, update: update.map { .success($0) }, isIgnored: false)
}

private func text(_ state: NotesState) -> String? {
	if case .notes(let string, _) = state { return string.string }
	return nil
}

@MainActor
final class RedesignDetailModelTest: XCTestCase {
	private var completions = [String: (ReleaseNotesProvider.ReleaseNotes) -> Void]()

	private func makeModel() -> DetailModel {
		DetailModel(loader: { [unowned self] app, completion in completions[app.name] = completion }, loadingDelay: .milliseconds(50))
	}

	private func wait() async throws { try await Task.sleep(for: .milliseconds(300)) }

	func testLoadingAppearsOnlyAfterTheDelay() async throws {
		let model = makeModel()
		model.show(app("Alpha"))
		guard case .none = model.notes else { return XCTFail("no spinner right away") }
		try await wait()
		guard case .loading = model.notes else { return XCTFail("expected loading, got \(model.notes)") }
	}

	func testStaleResultIsIgnored() async throws {
		let model = makeModel()
		model.show(app("Alpha"))
		model.show(app("Beta"))
		completions["Beta"]?(.success(NSAttributedString(string: "beta notes")))
		completions["Alpha"]?(.success(NSAttributedString(string: "alpha notes")))
		XCTAssertEqual(text(model.notes), "beta notes")
	}

	func testStaleLoadingTimerDoesNotOverwriteNewNotes() async throws {
		let model = makeModel()
		model.show(app("Alpha"))
		model.show(app("Beta"))
		completions["Beta"]?(.success(NSAttributedString(string: "beta notes")))
		try await wait()
		XCTAssertEqual(text(model.notes), "beta notes")
	}

	func testNoSelectionClearsNotes() {
		let model = makeModel()
		model.show(app("Alpha"))
		completions["Alpha"]?(.success(NSAttributedString(string: "alpha notes")))
		model.show(nil)
		XCTAssertNil(model.app)
		guard case .none = model.notes else { return XCTFail("expected no notes") }
	}

	func testRefreshDuringLoadingKeepsSpinner() async throws {
		let model = makeModel()
		model.show(app("Alpha"))
		try await wait()
		model.show(app("Alpha"))
		guard case .loading = model.notes else { return XCTFail("card went blank: \(model.notes)") }
		completions["Alpha"]?(.success(NSAttributedString(string: "alpha notes")))
		XCTAssertEqual(text(model.notes), "alpha notes")
	}

	func testRetryURLOnlyForHTTPNotes() {
		let model = makeModel()
		func retryURL(_ notes: App.Update.ReleaseNotes, name: String) -> URL? {
			model.show(app(name, notes: notes))
			completions[name]?(.failure(LatestError.releaseNotesUnavailable))
			guard case .failed(_, let url) = model.notes else { XCTFail("expected failure"); return nil }
			return url
		}
		let web = URL(string: "https://example.test/notes")!
		XCTAssertEqual(retryURL(.url(url: web), name: "Web"), web)
		XCTAssertNil(retryURL(.url(url: URL(fileURLWithPath: "/tmp/notes")), name: "File"))
		XCTAssertNil(retryURL(.html(string: "<p>x</p>"), name: "Inline"))
	}
}

final class RedesignNotesFormatTest: XCTestCase {
	func testFormatterRemovesDisallowedLinks() {
		let string = NSMutableAttributedString(string: "ab")
		string.addAttribute(.link, value: URL(string: "file:///etc/hosts")!, range: NSRange(location: 0, length: 1))
		string.addAttribute(.link, value: URL(string: "https://example.test")!, range: NSRange(location: 1, length: 1))
		let result = ReleaseNotesFormatter.format(string)
		XCTAssertNil(result.attribute(.link, at: 0, effectiveRange: nil))
		XCTAssertNotNil(result.attribute(.link, at: 1, effectiveRange: nil))
	}

	func testFormatterUsesLabelColor() {
		let string = NSAttributedString(string: "text", attributes: [.foregroundColor: NSColor.black])
		XCTAssertEqual(ReleaseNotesFormatter.format(string).attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, .labelColor)
	}

	@MainActor
	func testNotesFitProposedWidth() {
		let attachment = NSTextAttachment()
		attachment.image = NSImage(size: NSSize(width: 2000, height: 1000))
		attachment.bounds = NSRect(x: 0, y: 0, width: 2000, height: 1000)
		let string = NSMutableAttributedString(string: "https://example.test/" + String(repeating: "a", count: 400) + "\n")
		string.append(NSAttributedString(attachment: attachment))
		let view = ReleaseNotesTextView.makeTextView()
		let size = ReleaseNotesTextView.fit(view, to: ReleaseNotesFormatter.format(string), width: 400)
		XCTAssertLessThanOrEqual(size.width, 400)
		XCTAssertGreaterThan(size.height, 200, "the image is scaled, not dropped")
		XCTAssertLessThan(size.height, 500)
	}

	@MainActor
	func testRefreshWithSameNotesKeepsSelection() {
		let view = ReleaseNotesTextView.makeTextView()
		let shown = ReleaseNotesTextView.Coordinator()
		ReleaseNotesTextView.fit(view, to: NSAttributedString(string: "first line\nsecond line"), width: 300, shown: shown)
		view.setSelectedRange(NSRange(location: 0, length: 5))
		ReleaseNotesTextView.fit(view, to: NSAttributedString(string: "first line\nsecond line"), width: 300, shown: shown)
		XCTAssertEqual(view.selectedRange(), NSRange(location: 0, length: 5))
		ReleaseNotesTextView.fit(view, to: NSAttributedString(string: "first line\nsecond line"), width: 250, shown: shown)
		XCTAssertEqual(view.selectedRange(), NSRange(location: 0, length: 5), "a new width keeps the selection")
		ReleaseNotesTextView.fit(view, to: NSAttributedString(string: "other"), width: 250, shown: shown)
		XCTAssertEqual(view.string, "other")
	}
}
