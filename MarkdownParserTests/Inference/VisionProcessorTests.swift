import MLX
import MLXLMCommon
import Testing

@testable import LamoMLX

struct VisionProcessorTests {
    private let factor = 32
    private let minPixels = 65_536
    private let maxPixels = 16_777_216

    // MARK: - smart_resize

    @Test func smartResizeLeavesSmallImageAlone() throws {
        let (height, width) = try LFM3VLProcessor.smartResize(
            height: 512, width: 512, factor: factor,
            minPixels: minPixels, maxPixels: maxPixels)

        #expect(height == 512)
        #expect(width == 512)
    }

    @Test func smartResizeRoundsWidescreenFrame() throws {
        let (height, width) = try LFM3VLProcessor.smartResize(
            height: 720, width: 1280, factor: factor,
            minPixels: minPixels, maxPixels: maxPixels)

        #expect(height == 704)
        #expect(width == 1280)
    }

    @Test func smartResizeEnlargesTinyImageToTheMinimumBudget() throws {
        let (height, width) = try LFM3VLProcessor.smartResize(
            height: 100, width: 100, factor: factor,
            minPixels: minPixels, maxPixels: maxPixels)

        #expect(height == 256)
        #expect(width == 256)
    }

    @Test func smartResizeHonorsPerImageCap() throws {
        let (height, width) = try LFM3VLProcessor.smartResize(
            height: 1280, width: 1280, factor: factor,
            minPixels: minPixels, maxPixels: 1024 * 1024)

        #expect(height == 1024)
        #expect(width == 1024)
    }

    // MARK: - Placeholder expansion

    @Test func imageMarkersExpandToWholeBlocks() throws {
        let imageToken = 125_030
        let frames = [THW(1, 8, 8), THW(1, 4, 8)]
        let tokens = [7, imageToken, 8, imageToken, 9]

        let expanded = try LFM3VLProcessor.expandedPrompt(
            tokens, imageTokenId: imageToken, frames: frames, mergeSize: 2)

        #expect(expanded.count == 5 + (64 / 4 - 1) + (32 / 4 - 1))
        let first = try #require(expanded.first)
        #expect(first == 7)
        #expect(expanded[1 ..< 17].allSatisfy { $0 == imageToken })
        #expect(expanded[17] == 8)
        #expect(expanded[18 ..< 26].allSatisfy { $0 == imageToken })
        #expect(expanded[26] == 9)
    }

    @Test func placeholderCountMustMatchFrameCount() {
        #expect(throws: (any Error).self) {
            try LFM3VLProcessor.expandedPrompt(
                [1, 2, 3], imageTokenId: 2, frames: [], mergeSize: 2)
        }
    }

    // MARK: - Patch order

    @Test func patchifyUsesMergeBlockMajorOrder() {
        // Each pixel's value is its row-major index, so the first element of
        // every output row identifies the pixel its block starts at.
        let side = 8
        let values = (0 ..< side * side).map { Float($0) }
        let pixels = MLXArray(values, [1, side, side])

        let rows = LFM3VLProcessor.patchify(
            pixels, height: side, width: side,
            patchSize: 2, temporalPatchSize: 2, mergeSize: 2)

        #expect(rows.dim(0) == 16)
        #expect(rows.dim(1) == 8)

        let flat = rows.asArray(Float.self)
        let rowStarts = stride(from: 0, to: flat.count, by: 8).map { Int(flat[$0]) }
        #expect(
            rowStarts
                == [
                    0, 2, 16, 18, 4, 6, 20, 22,
                    32, 34, 48, 50, 36, 38, 52, 54
                ])
        // The first patch is duplicated along the temporal axis.
        #expect(Array(flat[0 ..< 8]).map { Int($0) } == [0, 1, 8, 9, 0, 1, 8, 9])
    }

    // MARK: - Cache splitting

    @Test func splitDropsWholeCachedImages() throws {
        let imageToken = 125_030
        let block = Array(repeating: imageToken, count: 16)
        let tokens = [7] + block + [8] + block + [9]
        let frames = [THW(1, 8, 8), THW(1, 8, 8)]

        let plan = try #require(
            LFM3VLModel.imageSplitPlan(
                tokenIds: tokens, frames: frames, droppingFirst: 18,
                imageTokenId: imageToken, mergeSize: 2))

        #expect(plan.rowOffset == 64)
        #expect(plan.frames.count == 1)
        let frame = try #require(plan.frames.first)
        #expect(frame.h == 8)
        #expect(frame.w == 8)
    }

    @Test func splitBeforeTheFirstImageKeepsEveryFrame() throws {
        let imageToken = 125_030
        let block = Array(repeating: imageToken, count: 16)
        let tokens = [7] + block + [8] + block
        let frames = [THW(1, 8, 8), THW(1, 8, 8)]

        let plan = try #require(
            LFM3VLModel.imageSplitPlan(
                tokenIds: tokens, frames: frames, droppingFirst: 1,
                imageTokenId: imageToken, mergeSize: 2))

        #expect(plan.rowOffset == 0)
        #expect(plan.frames.count == 2)
    }

    @Test func splitInsideAnImageBlockIsRejected() {
        let imageToken = 125_030
        let block = Array(repeating: imageToken, count: 16)
        let tokens = [7] + block + [8]

        let plan = LFM3VLModel.imageSplitPlan(
            tokenIds: tokens, frames: [THW(1, 8, 8)], droppingFirst: 5,
            imageTokenId: imageToken, mergeSize: 2)

        #expect(plan == nil)
    }

    @Test func splitThatLeavesNoImagesIsRejected() {
        let imageToken = 125_030
        let block = Array(repeating: imageToken, count: 16)
        let tokens = [7] + block + [8]

        let plan = LFM3VLModel.imageSplitPlan(
            tokenIds: tokens, frames: [THW(1, 8, 8)], droppingFirst: 18,
            imageTokenId: imageToken, mergeSize: 2)

        #expect(plan == nil)
    }

    @Test func splitRejectsPromptPayloadMismatch() {
        let imageToken = 125_030
        let tokens = [7] + Array(repeating: imageToken, count: 16)

        let plan = LFM3VLModel.imageSplitPlan(
            tokenIds: tokens, frames: [THW(1, 8, 8), THW(1, 8, 8)], droppingFirst: 1,
            imageTokenId: imageToken, mergeSize: 2)

        #expect(plan == nil)
    }
}
