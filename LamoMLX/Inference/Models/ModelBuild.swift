import Foundation

/// One published build of a helper model, pinned to a revision so a re-upload
/// cannot change what the app runs.
///
/// A model lists its builds newest first. The app downloads the first one and
/// goes on with an older one that is already on the device: nobody has to
/// download a model again because a smaller build came out.
nonisolated struct ModelBuild: Hashable, Sendable {
    let repositoryID: String
    let revision: String
    /// Approximate download size.
    let bytes: Int64

    /// The build to use: the newest one on the device, or the newest one.
    static func active(
        of builds: [ModelBuild], isInstalled: (ModelBuild) -> Bool
    ) -> ModelBuild {
        builds.first(where: isInstalled) ?? builds[0]
    }
}
