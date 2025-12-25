//
//  SwitchNodeView.swift
//  Telegram
//
//  Created by Белоусов Дмитрий on 24.12.25.
//

import UIKit

public protocol SwitchNodeView: UIView {
    var isOn: Bool { get set }
    func setOn(_ value: Bool, animated: Bool)
    var tintColor: UIColor! { get set }
    var onTintColor: UIColor? { get set }
    var backgroundColor: UIColor? { get set }
    var delegate: SwitchViewDelegate? { get set }
}
