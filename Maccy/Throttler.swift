import Foundation

// Based on https://www.craftappco.com/blog/2018/5/30/simple-throttling-in-swift.
class Throttler {
  var minimumDelay: TimeInterval

  private var workItem: DispatchWorkItem = DispatchWorkItem(block: {})
  private var previousRun: Date = Date.distantPast
  private let queue: DispatchQueue

  init(minimumDelay: TimeInterval, queue: DispatchQueue = DispatchQueue.main) {
    self.minimumDelay = minimumDelay
    self.queue = queue
  }

  func throttle(_ block: @escaping () -> Void) {
    // Cancel any existing work item if it has not yet executed
    cancel()

    // Re-assign workItem with the new block task,
    // resetting the previousRun time when it executes
    workItem = DispatchWorkItem { [weak self] in
      self?.previousRun = Date()
      block()
    }

    // Execute immediately if enough time has elapsed since the previous run;
    // otherwise debounce by minimumDelay.
    let delay = Date().timeIntervalSince(previousRun) >= minimumDelay ? 0 : minimumDelay
    if delay == 0 {
      queue.async(execute: workItem)
    } else {
      queue.asyncAfter(deadline: .now() + delay, execute: workItem)
    }
  }

  func cancel() {
    workItem.cancel()
  }
}
