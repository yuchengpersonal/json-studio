import AppKit

extension AppDelegate {
    func currentFoldTarget() -> String? {
        guard document != nil, !presentationPending else { return nil }
        let selected = output.text.selectedRange()
        if let region = output.stringProjection?.region(at: selected) { return region.id }
        let line = output.ruler.lineIndex.line(at: selected.location)
        if let marker = output.ruler.foldMarkers.first(where: { $0.line == line }) { return marker.path }
        let full = resultFullRange(selected)
        return presentationStore.index?.regions.filter {
            full.location >= $0.range.location && full.location <= NSMaxRange($0.range)
        }.min { $0.range.length < $1.range.length }?.path
    }
    @objc func toggleCurrentRegion(_ sender: Any?) {
        guard let target = currentFoldTarget() else { return }
        window.makeFirstResponder(output.text); toggle(target)
    }
    @objc func foldCurrentRegion(_ sender: Any?) {
        guard let target = currentFoldTarget() else { return }
        let folded = target.hasPrefix("s:") ? collapsedStrings.contains(target) : collapsed.contains(target)
        if !folded { window.makeFirstResponder(output.text); toggle(target) }
    }
    @objc func unfoldCurrentRegion(_ sender: Any?) {
        guard let target = currentFoldTarget() else { return }
        let folded = target.hasPrefix("s:") ? collapsedStrings.contains(target) : collapsed.contains(target)
        if folded { window.makeFirstResponder(output.text); toggle(target) }
    }
}
