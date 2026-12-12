import Foundation
import Testing

@testable import MoneyrillKit

@Suite struct SettingsTextTests {
  private func decode<T: Decodable>(_ json: String) throws -> T {
    try JSONDecoder().decode(T.self, from: Data(json.utf8))
  }

  @Test func scheduleFormChangesOnlyWhenSomethingDiffers() throws {
    let saved: SyncSchedule = try decode(
      """
      {"enabled":true,"frequency":"weekly","every":1,"weekday":2,"day":1,"time":"09:30","timezone":"UTC",
       "cron":"30 9 * * 2","source":"settings",
       "default":{"enabled":true,"frequency":"days","every":1,"weekday":0,"day":1,"time":"13:00","timezone":"UTC"}}
      """)
    var form = SettingsText.form(saved)
    #expect(!SettingsText.changed(form, from: saved))
    form.time = "10:00"
    #expect(SettingsText.changed(form, from: saved))
    #expect(SettingsText.clockParts("09:05") == (9, 5))
    #expect(SettingsText.clockText(hour: 9, minute: 5) == "09:05")
  }

  @Test func archiveIsCheckedBeforeItIsSent() throws {
    let good = #"{"version":1,"tables":{"accounts":[{},{}],"balance_snapshots":[{}]}}"#
    let preview = try ArchivePreview.read(Data(good.utf8))
    #expect(preview.sentence == "2 accounts · 1 balance snapshots · 0 holdings snapshots")
    for bad in ["nonsense", #"{"version":2,"tables":{"accounts":[]}}"#, #"{"version":1}"#] {
      #expect(throws: ArchivePreview.Invalid.self) { try ArchivePreview.read(Data(bad.utf8)) }
    }
  }

  @Test func monarchSummaryLines() throws {
    let summary: MonarchSummary = try decode(
      """
      {"committed":false,"accounts":[],"newCategories":[],"futureRows":0,"unreadableRows":3,"unreadableLines":[4,5],
       "totals":{"rows":9,"notBankOrCard":0,"toImport":2,"toMerge":1,"keptYours":0,"leftOut":0,"alreadyImported":0}}
      """)
    #expect(
      SettingsText.monarchLines(summary) == [
        "2 older transactions would be added", "1 Plaid transactions would get Monarch's category or notes",
        "3 could not be read (lines 4, 5, …)",
      ])
  }

  @Test func agoInWords() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let style = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    let at = { (days: Double) in now.addingTimeInterval(-days * 86400).formatted(style) }
    #expect(SettingsText.ago(at(0.2), now: now) == "today")
    #expect(SettingsText.ago(at(1.5), now: now) == "yesterday")
    #expect(SettingsText.ago(at(4), now: now) == "4 days ago")
  }
}
