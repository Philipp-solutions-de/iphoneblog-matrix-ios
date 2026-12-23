import Combine

extension Publisher where Failure == Never {
    /// `values`, but none is lost while the reader still works on an earlier one (hub#142).
    ///
    /// Combine's `values` asks for one value at a time, and of two sent in between, a publisher as
    /// `combineLatest` drops the second. A thread whose start was reached just before its messages
    /// arrived stayed empty that way: nothing sends the messages again.
    var everyValue: AsyncPublisher<Publishers.Buffer<Self>> {
        buffer(size: .max, prefetch: .byRequest, whenFull: .dropOldest).values
    }
}
