# Old Data Convention

Tests start with an empty store, so they can't notice an update that crashes
or loses data for people who already use the app. This convention keeps a
small sample of the data each release saves, and a test that opens every
sample with today's code. Used by `/apple:plan`, `/apple:verify`,
`/apple:ship` and `/apple:milestone`.

Covers SwiftData stores and Codable files. Not covered: Core Data models,
UserDefaults, Keychain, and the CloudKit production schema.

## Where things live

- Samples: `<TestTarget>/OldData/<version>.store` (or `.json` etc. for a
  Codable file), committed to git. Named for the release, never changed
  afterwards. If `.gitignore` excludes them, `git add -f`.
- Tests: `OldDataTests.swift` in the same target. The folder must be copied
  into the test bundle (automatic in Xcode 16+ synchronized folders; in a
  package: `resources: [.copy("OldData")]`).

## The sample

**Made-up data only**, written by a test. Never copy a real user's store, or
your own. Fill **every** field: at least one row per model, every optional
set, every list and nested struct non-empty. A changed type inside an empty
list opens without any problem and crashes for the people who have one.

```swift
@MainActor final class SaveSample: XCTestCase {
    /// Runs only when SAMPLE_DIR is set. See OLD-DATA.md.
    func testSaveSample() throws {
        guard let dir = ProcessInfo.processInfo.environment["SAMPLE_DIR"] else { throw XCTSkip("release only") }
        let container = try [container with the app's models](at: URL(fileURLWithPath: dir).appendingPathComponent("sample.store"))
        let context = container.mainContext
        // insert one of every model, every field filled
        try context.save()
        withExtendedLifetime(container) {}
    }
}
```

Run it on a **simulator or Mac**, then pack the store into one file:

```bash
export SAMPLE="$(mktemp -d)"
TEST_RUNNER_SAMPLE_DIR="$SAMPLE" xcodebuild test -scheme [Scheme] -destination '[simulator]' \
  -parallel-testing-enabled NO -only-testing:[TestTarget]/SaveSample      # swift test: SAMPLE_DIR="$SAMPLE"
bash ~/.claude/swiftship-templates/_scripts/old-data.sh pack "$SAMPLE/sample.store" "[TestTarget]/OldData/[version].store"
```

`EMPTY` lines name models with no rows and fields that are never set: fill
them in and make the sample again (delete the file first), unless the app
really never sets that field.

**For a release that is already out**, the sample must be written by *that*
version's code. Use a throwaway copy, never your working tree:
`git worktree add "$(mktemp -d)/old" [tag]`, put the `SaveSample` class in an
existing test file there (no project change needed), run the same commands
inside it, then `git worktree remove --force` it. If the old version no longer
builds with today's Xcode, say so and record a gap. Don't write the sample
with today's code and call it old.

## The test

One test per sample, on a **copy**, because opening a store migrates it:

```swift
@MainActor final class OldDataTests: XCTestCase {
    func testOpens1_2_0() throws {
        let bundle = Bundle(for: Self.self)     // in a package: Bundle.module
        let sample = try XCTUnwrap(bundle.url(forResource: "1.2.0", withExtension: "store", subdirectory: "OldData")
            ?? bundle.url(forResource: "1.2.0", withExtension: "store"))     // Xcode may flatten the folder
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".store")
        try FileManager.default.copyItem(at: sample, to: copy)
        let container = try [the app's own container, at a URL](at: copy)
        let notes = try container.mainContext.fetch(FetchDescriptor<Note>(sortBy: [SortDescriptor(\.title)]))
        XCTAssertEqual(notes.count, 3)
        XCTAssertEqual(notes.map(\.title), ["Note 1", "Note 2", "Note 3"])
        // every other field, nested struct and relationship
        withExtendedLifetime(container) {}
    }
}
```

- **Check values, not just that it opens.** A renamed property or model
  without `@Attribute(originalName:)` or a migration plan opens with no error,
  and every old value is gone.
- **Read every field.** A changed type inside a stored struct opens fine and
  crashes only when that field is read. A crash counts as a failure.
- **Use the app's own models and migration plan**, but not a path that starts
  fresh when the store won't open; that hides the failure.
- Use `cloudKitDatabase: .none`, so the test never syncs.

## When it fails

Fix the model, not the sample or the test: give the new property a default,
use `originalName`, or write a migration. Delete a sample only when the app no
longer supports updating from that version, and say so in the report.
