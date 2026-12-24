import Foundation
import SwiftUI

struct SponsorAd: Codable, Identifiable, Equatable {
  var id: String
  var sponsor: String
  var headline: String
  var detail: String
  var action: String
  var url: String

  static let house = SponsorAd(
    id: "kitech-services",
    sponsor: "KITECH",
    headline: "",
    detail: "",
    action: "",
    url: ""
  )
}

private struct SponsorAdFeed: Codable {
  var ads: [SponsorAd]
}

@MainActor final class AdService: ObservableObject {
  static let shared = AdService()
  @Published private(set) var ads = [SponsorAd.house]
  @Published private(set) var index = 0
  private let cacheKey = "paytrail.cachedSponsorAds.v1"
  private var lastRefresh: Date?
  private var lastRefreshURL = ""

  private init() {
    if let data = UserDefaults.standard.data(forKey: cacheKey),
      let feed = try? JSONDecoder().decode(SponsorAdFeed.self, from: data)
    {
      ads = [.house] + Self.valid(feed.ads)
    }
  }

  var current: SponsorAd { ads[min(index, ads.count - 1)] }

  func advance() {
    guard ads.count > 1 else { return }
    index = (index + 1) % ads.count
  }

  func refresh(feedURL raw: String) async {
    guard let url = URL(string: raw.clean), url.scheme?.lowercased() == "https",
      url.host != nil,
      !(lastRefreshURL == raw && lastRefresh.map({ Date().timeIntervalSince($0) < 900 }) == true)
    else { return }
    lastRefresh = Date()
    lastRefreshURL = raw
    do {
      var request = URLRequest(url: url)
      request.timeoutInterval = 8
      let (data, response) = try await URLSession.shared.data(for: request)
      guard (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 256_000 else { return }
      let feed = try JSONDecoder().decode(SponsorAdFeed.self, from: data)
      let sponsors = Self.valid(feed.ads)
      guard !sponsors.isEmpty else { return }
      UserDefaults.standard.set(try JSONEncoder().encode(SponsorAdFeed(ads: sponsors)), forKey: cacheKey)
      ads = [.house] + sponsors
      index = 0
    } catch {
      // Keep the last verified feed or bundled house advert available offline.
    }
  }

  private static func valid(_ values: [SponsorAd]) -> [SponsorAd] {
    Array(values.filter { ad in
      ad.id.count <= 80 && !ad.id.isEmpty && !ad.sponsor.clean.isEmpty
        && !ad.headline.clean.isEmpty && ad.headline.count <= 100
        && ad.detail.count <= 180 && ad.action.count <= 32
        && URL(string: ad.url)?.scheme?.lowercased() == "https"
        && URL(string: ad.url)?.host != nil
    }.prefix(20))
  }
}

struct AdBanner: View {
  @ObservedObject private var service = AdService.shared
  @AppStorage("paytrailAdFeedURL") private var feedURL = ""
  @Environment(\.openURL) private var openURL
  @State private var rotation: Task<Void, Never>?

  var body: some View {
    Group {
      if service.current.id == SponsorAd.house.id {
        HStack(spacing: 0) {
          houseOffer("Domain names", price: "RWF 15,000", icon: "globe")
          Rectangle().fill(.white.opacity(0.18)).frame(width: 1).padding(.vertical, 11)
          houseOffer("Business email", price: "From RWF 0", icon: "envelope")
          Rectangle().fill(.white.opacity(0.18)).frame(width: 1).padding(.vertical, 11)
          houseOffer("Suite Pro", price: "12,000 / month", icon: "server.rack")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.025, green: 0.10, blue: 0.20))
        .overlay(alignment: .topLeading) { marker.padding(5) }
        .accessibilityLabel("Advertisement: domains 15,000 RWF, business email from zero, Suite Pro 12,000 RWF per month")
      } else {
        Button {
          if let url = URL(string: service.current.url) { openURL(url) }
        } label: {
          HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
              Text(service.current.sponsor.uppercased()).font(.caption2.bold()).foregroundStyle(.white.opacity(0.75))
              Text(service.current.headline).font(.subheadline.bold()).lineLimit(1)
              Text(service.current.detail).font(.caption).lineLimit(1).foregroundStyle(.white.opacity(0.86))
            }
            Spacer(minLength: 4)
            Text(service.current.action).font(.caption.bold()).lineLimit(1)
              .padding(.horizontal, 11).padding(.vertical, 8)
              .background(Color.white.opacity(0.18), in: Capsule())
          }
          .foregroundStyle(.white).padding(.horizontal, 16)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(LinearGradient(colors: [pine, Color(red: 0.02, green: 0.19, blue: 0.18)], startPoint: .topLeading, endPoint: .bottomTrailing))
          .overlay(alignment: .topLeading) { marker.padding(7) }
        }.buttonStyle(.plain)
      }
    }
    .frame(height: 68).frame(maxWidth: .infinity)
    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(.primary.opacity(0.08), lineWidth: 0.5))
    .padding(.horizontal, 12).padding(.vertical, 4)
    .task {
      await service.refresh(feedURL: feedURL)
      rotation?.cancel()
      rotation = Task { @MainActor in
        while !Task.isCancelled {
          try? await Task.sleep(nanoseconds: 8_000_000_000)
          guard !Task.isCancelled else { return }
          withAnimation(.easeInOut(duration: 0.25)) { service.advance() }
        }
      }
    }
    .onChange(of: feedURL) { _, value in
      Task { await service.refresh(feedURL: value) }
    }
    .onDisappear { rotation?.cancel(); rotation = nil }
  }

  private var marker: some View {
    Text("AD").font(.system(size: 8, weight: .bold))
      .tracking(0.4).foregroundStyle(.white)
      .padding(.horizontal, 5).padding(.vertical, 2)
      .background(.black.opacity(0.62), in: Capsule())
  }

  private func houseOffer(_ name: String, price: String, icon: String) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Image(systemName: icon).font(.system(size: 12, weight: .medium))
        .foregroundStyle(Color(red: 0.20, green: 0.60, blue: 1.0))
      Text(name).font(.system(size: 10, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
      Text(price).font(.system(size: 9, weight: .medium)).foregroundStyle(.white.opacity(0.75))
        .lineLimit(1).minimumScaleFactor(0.8)
    }
    .foregroundStyle(.white)
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.leading, 10)
    .padding(.top, 12)
  }
}
