//
//  SwitchViewDelegate.swift
//  Telegram
//
//  Created by Белоусов Дмитрий on 24.12.25.
//

import UIKit

public protocol SwitchViewDelegate: AnyObject {
    /// Вызывается при изменении состояния свитчера
    func switchView(_ view: SwitchNodeView, didChangeValue isOn: Bool)
}
