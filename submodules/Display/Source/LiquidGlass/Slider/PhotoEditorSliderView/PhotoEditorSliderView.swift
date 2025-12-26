//
//  PhotoEditorSliderView.swift
//  Display
//
//  Created by Белоусов Дмитрий on 25.12.25.
//

import UIKit
import LegacyComponents

public protocol PhotoEditorSliderView: UIControl {
    
    // Callbacks (ObjC blocks without nullability -> IUO in Swift)
    var interactionBegan: (() -> Void)! { get set }
    var interactionEnded: (() -> Void)! { get set }
    var reset: (() -> Void)! { get set }

    // Values
    var value: CGFloat { get set }
    var minimumValue: CGFloat { get set }
    var maximumValue: CGFloat { get set }
    var startValue: CGFloat { get set }
    var lowerBoundValue: CGFloat { get set }
    var minimumUndottedValue: Int { get set }
    var markValue: CGFloat { get set }

    // Appearance (ObjC object pointers -> IUO in Swift)
    var lineSize: CGFloat { get set }
    var trackCornerRadius: CGFloat { get set }
    var knobPadding: CGFloat { get set }
    var dotSize: CGFloat { get set }
    var backColor: UIColor! { get set }
    var trackColor: UIColor! { get set }
    var startColor: UIColor! { get set }
    var lowerBoundTrackColor: UIColor! { get set }
    var bordered: Bool { get set }

    // Modes
    var positionsCount: Int { get set }
    var useLinesForPositions: Bool { get set }
    var markPositions: Bool { get set }
    var displayEdges: Bool { get set }
    var disableSnapToPositions: Bool { get set }
    var enablePanHandling: Bool { get set }
    var enableEdgeTap: Bool { get set }
    var limitValueChangedToLatestState: Bool { get set }
    var interfaceOrientation: UIInterfaceOrientation { get set }

    // Methods
    func setValue(_ value: CGFloat, animated: Bool)
    func increase()
    func decrease()
    
}
