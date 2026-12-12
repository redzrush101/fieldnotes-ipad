import SwiftUI
import UIKit
import VisionKit

/// Wraps VisionKit's document camera so SwiftUI can scan one or more pages and
/// hand them back as images.
struct DocumentScannerView: UIViewControllerRepresentable {
    /// Every scanned page, in the order the camera captured them.
    var onCompletion: ([UIImage]) -> Void
    var onCancel: () -> Void
    var onFailure: (Error) -> Void

    /// The scanner needs a camera, so it is unavailable in some simulators.
    static var isSupported: Bool {
        VNDocumentCameraViewController.isSupported
    }

    init(
        onCompletion: @escaping ([UIImage]) -> Void,
        onCancel: @escaping () -> Void,
        onFailure: @escaping (Error) -> Void = { _ in }
    ) {
        self.onCompletion = onCompletion
        self.onCancel = onCancel
        self.onFailure = onFailure
    }

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(
        _ controller: VNDocumentCameraViewController,
        context: Context
    ) {
        context.coordinator.parent = self
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        var parent: DocumentScannerView

        init(parent: DocumentScannerView) {
            self.parent = parent
        }

        func documentCameraViewController(
            _ controller: VNDocumentCameraViewController,
            didFinishWith scan: VNDocumentCameraScan
        ) {
            var pages: [UIImage] = []
            pages.reserveCapacity(scan.pageCount)
            for index in 0..<scan.pageCount {
                pages.append(scan.imageOfPage(at: index))
            }
            parent.onCompletion(pages)
        }

        func documentCameraViewControllerDidCancel(
            _ controller: VNDocumentCameraViewController
        ) {
            parent.onCancel()
        }

        func documentCameraViewController(
            _ controller: VNDocumentCameraViewController,
            didFailWithError error: Error
        ) {
            parent.onFailure(error)
        }
    }
}
