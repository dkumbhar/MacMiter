import Testing
@testable import MacMiterApp

@Suite struct AppTargetImportTests {
    @Test @MainActor func appTypesAreReachableFromTests() {
        #expect(SwitcherViewModel.maxColumns == 4)
        #expect(SwitcherViewModel.maxRows == 3)
    }
}
