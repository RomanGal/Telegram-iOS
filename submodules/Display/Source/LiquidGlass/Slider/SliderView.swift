//
//  SliderView.swift
//  Telegram
//
//  Created by Белоусов Дмитрий on 26.12.25.
//

import UIKit

public func SliderView() -> PhotoEditorSliderView {
    if #available(iOS 26.0, *) {
        NativePhotoEditorSliderView()
    } else {
        LiquidGlassPhotoEditorSliderView()
    }
}
