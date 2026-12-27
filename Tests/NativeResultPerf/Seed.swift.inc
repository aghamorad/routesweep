
// Appended to a disposable compiler input only: no setter or fixture switch in the product.
extension SweepEngine {
    func seedForNativeResultFixture(_ rows: [SweepResult]) {
        precondition(!isRunning)
        results = rows
        let worked = rows.filter { $0.outcome == .succeeded }.count
        accounting = SweepAccounting(scheduled: rows.count, succeeded: worked, failed: rows.count - worked)
        stopReason = .completed
    }
}
