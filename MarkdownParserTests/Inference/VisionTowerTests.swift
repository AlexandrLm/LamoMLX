import MLX
import Testing

@testable import LamoMLX

struct VisionTowerTests {
    /// The depthwise conv sees a spatial raster, while the rest of the tower
    /// keeps merge-block-major tokens. A wrong block order scrambles the grid
    /// for every convolution layer (8 of 14), so this checks a non-square block
    /// grid where the old `[blockH, merge, blockW, merge]` view differs.
    @Test func rasterMatchesTheReferenceBlockLayout() {
        let gridHeight = 8
        let gridWidth = 16
        let mergeSize = 2
        let blockWidth = gridWidth / mergeSize

        let tokens = MLXArray(
            (0 ..< gridHeight * gridWidth).map { Float($0) },
            [gridHeight * gridWidth, 1])

        let raster = LFM3VLVisionConv.rasterized(
            tokens, gridHeight: gridHeight, gridWidth: gridWidth, mergeSize: mergeSize)
        let values = raster.asArray(Float.self).map { Int($0) }

        var expected: [Int] = []
        expected.reserveCapacity(gridHeight * gridWidth)
        for row in 0 ..< gridHeight {
            for column in 0 ..< gridWidth {
                let blockRow = row / mergeSize
                let mergeRow = row % mergeSize
                let blockColumn = column / mergeSize
                let mergeColumn = column % mergeSize
                expected.append(
                    ((blockRow * blockWidth + blockColumn) * mergeSize + mergeRow)
                        * mergeSize + mergeColumn)
            }
        }

        #expect(values == expected)
    }

    @Test func blocksRoundTripThroughTheRaster() {
        let gridHeight = 8
        let gridWidth = 16
        let mergeSize = 2
        let count = gridHeight * gridWidth
        let tokens = MLXArray((0 ..< count).map { Float($0) }, [count, 1])

        let raster = LFM3VLVisionConv.rasterized(
            tokens, gridHeight: gridHeight, gridWidth: gridWidth, mergeSize: mergeSize)
        let restored = LFM3VLVisionConv.blockified(
            raster, gridHeight: gridHeight, gridWidth: gridWidth, mergeSize: mergeSize)

        #expect(restored.asArray(Float.self).map { Int($0) } == Array(0 ..< count))
    }
}
