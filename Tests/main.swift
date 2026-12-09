import Foundation

labelAlphabetTests()
settingsTests()
labelStoreTests()
hintBuilderTests()
screenGeometryTests()
keyNumberingTests()
overlayLevelTests()

print(failures == 0 ? "all tests passed" : "\(failures) failures")
exit(failures == 0 ? 0 : 1)
