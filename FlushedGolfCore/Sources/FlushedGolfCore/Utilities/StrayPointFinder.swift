// MARK: - StrayPointFinder.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Finds club head detections that disagree with the curve their neighbours make.
//
// What the strays are (read from frames of IMG_0066, 15 Nov 2026): in the middle of the backswing
// the detector now and then puts the "club head" part-way down the shaft, at confidence 0.3–0.8,
// with the real head in plain view. One frame it is on the head, the next a fifth of the picture's
// height short. Left in, they pull the drawn backswing inside the real one.
//
// What was not done, and why. The obvious rule, "the club cannot suddenly get shorter", is wrong
// from behind: when the shaft points at the camera, halfway back and again just before impact, the
// head really does sit on the hands in the picture, and its distance from the grip really does drop
// to nothing and come back within a dozen frames. A rule on the club's apparent length removes
// exactly those frames. So no rule about the club or the golfer is used here.
//
// What is done: Cleveland's robust local regression. A quadratic in time is fitted to the points
// around each point; points far from the fit, measured against how scattered their neighbourhood
// is, lose weight; the fit is repeated. A point that ends with no weight, and that the points on
// neither side of it lead to, is a stray: its neighbours do not back it up. A real feature of the
// path is something the neighbours agree on. Where most of a neighbourhood is wrong the fit follows
// the wrong points and nothing is flagged: this cannot rescue a stretch the detector lost.

import CoreGraphics
import Foundation

public struct StrayPointFinder: Sendable {
    public struct Sample: Sendable, Equatable {
        public let time: TimeInterval
        /// Display space [0,1]
        public let position: CGPoint

        public init(time: TimeInterval, position: CGPoint) {
            self.time = time
            self.position = position
        }
    }

    public struct Configuration: Sendable {
        /// When false nothing is flagged
        public var enabled: Bool
        /// Neighbours further than this in time are ignored, seconds
        public var window: TimeInterval
        /// Width of the Gaussian weighting inside the window, seconds
        public var sigma: TimeInterval
        /// Refits after the first
        public var iterations: Int
        /// A point this many times the neighbourhood's median miss from the fit has no weight.
        /// Cleveland's value.
        public var scale: Double
        /// The neighbourhood's median miss is never taken as less than this, frame heights: where
        /// the detector is steady to a pixel, a point three pixels off is not a stray.
        public var minSpread: Double
        /// Fewer neighbours than this (the point itself not counted) and the point is left alone
        public var minNeighbours: Int
        /// Width / height of the displayed video, so sideways and vertical misses compare
        public var aspect: CGFloat

        public init(
            enabled: Bool = true,
            window: TimeInterval = 0.05,
            sigma: TimeInterval = 0.025,
            iterations: Int = 3,
            scale: Double = 6,
            minSpread: Double = 0.004,
            minNeighbours: Int = 6,
            aspect: CGFloat = 1
        ) {
            self.enabled = enabled
            self.window = window
            self.sigma = sigma
            self.iterations = iterations
            self.scale = scale
            self.minSpread = minSpread
            self.minNeighbours = minNeighbours
            self.aspect = aspect
        }
    }

    public var configuration: Configuration

    public init(configuration: Configuration = .init()) {
        self.configuration = configuration
    }

    /// Indices into `samples` (which must be in time order) of the strays.
    public func strays(in samples: [Sample]) -> [Int] {
        guard configuration.enabled, samples.count > configuration.minNeighbours else { return [] }
        let count = samples.count

        // Each point's neighbourhood, by index range
        var lower = [Int](repeating: 0, count: count)
        var upper = [Int](repeating: 0, count: count)
        var first = 0
        var last = 0
        for index in 0 ..< count {
            while samples[index].time - samples[first].time > configuration.window { first += 1 }
            if last < index { last = index }
            while last + 1 < count, samples[last + 1].time - samples[index].time <= configuration.window { last += 1 }
            lower[index] = first
            upper[index] = last
        }

        var robustness = [Double](repeating: 1, count: count)
        var misses = [Double](repeating: 0, count: count)
        var judged = [Bool](repeating: false, count: count)

        for _ in 0 ... configuration.iterations {
            // Fit each point from its neighbourhood, itself included, with the current weights
            for index in 0 ..< count {
                let range = lower[index] ... upper[index]
                guard range.count - 1 >= configuration.minNeighbours else { continue }
                var taus: [Double] = []
                var xs: [Double] = []
                var ys: [Double] = []
                var weights: [Double] = []
                for other in range {
                    let tau = samples[other].time - samples[index].time
                    let kernel = exp(-0.5 * (tau / configuration.sigma) * (tau / configuration.sigma))
                    taus.append(tau)
                    xs.append(Double(samples[other].position.x))
                    ys.append(Double(samples[other].position.y))
                    weights.append(kernel * robustness[other])
                }
                // Enough weight has to be left on each side for the fit to mean anything
                let before = zip(taus, weights).filter { $0.0 < 0 }.reduce(0) { $0 + $1.1 }
                let after = zip(taus, weights).filter { $0.0 > 0 }.reduce(0) { $0 + $1.1 }
                guard before > 0.5, after > 0.5,
                      let fx = ConfidenceWeightedTrailSmoother.weightedQuadraticAtZero(taus, xs, weights),
                      let fy = ConfidenceWeightedTrailSmoother.weightedQuadraticAtZero(taus, ys, weights)
                else { continue }
                let dx = (Double(samples[index].position.x) - fx) * Double(configuration.aspect)
                let dy = Double(samples[index].position.y) - fy
                misses[index] = (dx * dx + dy * dy).squareRoot()
                judged[index] = true
            }

            // Weight each point by its miss against the median miss of its neighbourhood
            var next = robustness
            for index in 0 ..< count where judged[index] {
                let nearby = (lower[index] ... upper[index]).filter { judged[$0] }.map { misses[$0] }.sorted()
                guard !nearby.isEmpty else { continue }
                let spread = max(nearby[nearby.count / 2], configuration.minSpread)
                let ratio = misses[index] / (configuration.scale * spread)
                next[index] = ratio >= 1 ? 0 : (1 - ratio * ratio) * (1 - ratio * ratio)
            }
            robustness = next
        }

        // A point with no weight is a stray unless the path on one side of it leads to it. At a
        // turn too sharp for one curve through both sides (a perfect V loses its three tip points
        // to the test above), the points before the turn still run straight into the tip, and so
        // do the points after it. A stray is off both.
        return (0 ..< count).filter { index in
            guard judged[index], robustness[index] == 0 else { return false }
            let nearby = (lower[index] ... upper[index]).filter { judged[$0] }.map { misses[$0] }.sorted()
            let limit = configuration.scale * max(nearby.isEmpty ? 0 : nearby[nearby.count / 2], configuration.minSpread)
            for side in [lower[index] ..< index, (index + 1) ..< (upper[index] + 1)] {
                guard side.count >= 4 else { continue }
                var taus: [Double] = []
                var xs: [Double] = []
                var ys: [Double] = []
                var weights: [Double] = []
                for other in side {
                    let tau = samples[other].time - samples[index].time
                    taus.append(tau)
                    xs.append(Double(samples[other].position.x))
                    ys.append(Double(samples[other].position.y))
                    weights.append(exp(-0.5 * (tau / configuration.sigma) * (tau / configuration.sigma)) * robustness[other])
                }
                guard weights.reduce(0, +) > 0.5,
                      let fx = ConfidenceWeightedTrailSmoother.weightedQuadraticAtZero(taus, xs, weights),
                      let fy = ConfidenceWeightedTrailSmoother.weightedQuadraticAtZero(taus, ys, weights)
                else { continue }
                let dx = (Double(samples[index].position.x) - fx) * Double(configuration.aspect)
                let dy = Double(samples[index].position.y) - fy
                if (dx * dx + dy * dy).squareRoot() < limit { return false }
            }
            return true
        }
    }
}
