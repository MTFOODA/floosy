import Foundation

// Runs the actual Foundation/ICU screening implementation, not a Dart port.
// Synthetic fixtures contain no real bank identifiers or personal messages.
struct Fixture: Decodable {
  let name: String
  let body: String
  let expected: String
}

guard CommandLine.arguments.count == 2 else {
  fatalError("Usage: bank-filter-test <fixtures.json>")
}
let fixtures = try JSONDecoder().decode([Fixture].self,
  from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
var failures = 0
for fixture in fixtures {
  let actual = BankMessageFilter.decision(fixture.body).rawValue
  if actual != fixture.expected {
    failures += 1
    print("FAIL \(fixture.name): expected \(fixture.expected), got \(actual)")
  }
}
guard failures == 0 else { fatalError("\(failures) filter fixtures failed") }
print("Passed \(fixtures.count) native bank-message filter fixtures")
