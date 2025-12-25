//
//  SystemSwitchNodeView.swift
//  Telegram
//
//  Created by Белоусов Дмитрий on 24.12.25.
//

import UIKit

final class SystemSwitchNodeView: UISwitch, SwitchNodeView {
    
    weak var delegate: SwitchViewDelegate?
    
    override class var layerClass: AnyClass {
        if #available(iOS 26.0, *) {
            return super.layerClass
        } else {
            return SystemSwitchNodeViewLayer.self
        }
    }
    
    public override init(frame: CGRect) {
        super.init(frame: frame)
        commonInit()
    }
    
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }
    
    private func commonInit() {
        self.addTarget(self, action: #selector(switchValueChanged(_:)), for: .valueChanged)
    }
    
    @objc func switchValueChanged(_ view: UISwitch) {
        delegate?.switchView(self, didChangeValue: view.isOn)
    }
}

private final class SystemSwitchNodeViewLayer: CALayer {
    override func setNeedsDisplay() {
    }
}
