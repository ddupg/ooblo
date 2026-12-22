import AppKit
import SwiftUI

struct CompactInboxScroller: NSViewRepresentable {
    func makeNSView(context: Context) -> Marker { Marker() }

    func updateNSView(_ view: Marker, context: Context) {
        view.configureScroller()
    }

    final class Marker: NSView {
        private weak var observedScrollView: NSScrollView?
        private var styleObservation: NSKeyValueObservation?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil {
                observedScrollView = nil
                styleObservation = nil
                return
            }
            DispatchQueue.main.async { [weak self] in self?.configureScroller() }
        }

        func configureScroller() {
            guard window != nil, let scrollView = enclosingScrollView else { return }
            if observedScrollView !== scrollView {
                observedScrollView = scrollView
                // SwiftUI can reapply the window's scroller style after attaching the content.
                styleObservation = scrollView.observe(\.scrollerStyle) { [weak self] _, _ in
                    DispatchQueue.main.async { [weak self] in self?.configureScroller() }
                }
            }
            guard let scroller = scrollView.verticalScroller,
                scrollView.scrollerStyle != .overlay || scroller.controlSize != .mini
            else { return }
            if scrollView.scrollerStyle != .overlay { scrollView.scrollerStyle = .overlay }
            scrollView.verticalScroller?.controlSize = .mini
            scrollView.tile()
        }
    }
}
