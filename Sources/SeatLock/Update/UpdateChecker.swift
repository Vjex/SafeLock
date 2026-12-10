import Foundation

struct UpdateManifest: Codable, Equatable {
    let latestVersion: String
    let minimumVersion: String
    let downloadURL: URL
    let releaseNotes: String?
}

struct AppVersion: Comparable {
    let components: [Int]

    init(_ text: String) {
        components = text.split(separator: ".").map { part in Int(part.prefix { character in character.isNumber }) ?? 0 }
    }

    private func component(at index: Int) -> Int {
        index < components.count ? components[index] : 0
    }

    static func < (left: AppVersion, right: AppVersion) -> Bool {
        for index in 0..<max(left.components.count, right.components.count) {
            let leftValue = left.component(at: index)
            let rightValue = right.component(at: index)
            if leftValue != rightValue {
                return leftValue < rightValue
            }
        }
        return false
    }

    static func == (left: AppVersion, right: AppVersion) -> Bool {
        !(left < right) && !(right < left)
    }
}

enum UpdateDecision: Equatable {
    case upToDate
    case optional(UpdateManifest)
    case mandatory(UpdateManifest)

    static func decide(currentVersion: String, manifest: UpdateManifest, skippedVersion: String?) -> UpdateDecision {
        let current = AppVersion(currentVersion)
        if current < AppVersion(manifest.minimumVersion) {
            return .mandatory(manifest)
        }
        guard current < AppVersion(manifest.latestVersion), skippedVersion != manifest.latestVersion else {
            return .upToDate
        }
        return .optional(manifest)
    }
}

enum UpdateError: LocalizedError {
    case badStatus(Int)
    case emptyResponse
    case appNotFound
    case signatureMismatch
    case notNewer(String)
    case installFailed(String)

    var errorDescription: String? {
        switch self {
        case let .badStatus(code): return "The update server answered with HTTP \(code)."
        case .emptyResponse: return "The update server sent nothing back."
        case .appNotFound: return "The downloaded file does not contain Safe Lock."
        case .signatureMismatch: return "The download is not signed by the Safe Lock developer, so it was not installed."
        case let .notNewer(version): return "The download (\(version)) is not newer than this version."
        case let .installFailed(details): return "Could not prepare the update: \(details)"
        }
    }
}

final class UpdateChecker {
    static let defaultManifestURL = URL(string: "https://github.com/Vjex/SeatLock/releases/latest/download/update.json")!
    static let releasesPageURL = URL(string: "https://github.com/Vjex/SeatLock/releases/latest")!

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    private let manifestURL: URL

    init(manifestURL: URL) {
        self.manifestURL = manifestURL
    }

    func fetch(completion: @escaping (Result<UpdateManifest, Error>) -> Void) {
        let request = URLRequest(url: manifestURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        URLSession.shared.dataTask(with: request) { data, response, error in
            let result: Result<UpdateManifest, Error>
            if let error {
                result = .failure(error)
            } else if let httpResponse = response as? HTTPURLResponse, !(200..<300).contains(httpResponse.statusCode) {
                result = .failure(UpdateError.badStatus(httpResponse.statusCode))
            } else if let data, !data.isEmpty {
                result = Result { try JSONDecoder().decode(UpdateManifest.self, from: data) }
            } else {
                result = .failure(UpdateError.emptyResponse)
            }
            DispatchQueue.main.async { completion(result) }
        }.resume()
    }
}
