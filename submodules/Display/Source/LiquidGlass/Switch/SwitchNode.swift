import Foundation
import UIKit
import AsyncDisplayKit

open class SwitchNode: ASDisplayNode {
    public var valueUpdated: ((Bool) -> Void)?
    var delegate: SwitchViewDelegate?
    
    private var switchView: SwitchNodeView! {
        return (self.view as! SwitchNodeView)
    }
    
    public var frameColor = UIColor(rgb: 0xe0e0e0) {
        didSet {
            if self.isNodeLoaded {
                if oldValue != self.frameColor {
                    switchView.tintColor = self.frameColor
                }
            }
        }
    }
    public var handleColor = UIColor(rgb: 0xffffff) {
        didSet {
            if self.isNodeLoaded {
                //(self.view as! UISwitch).thumbTintColor = self.handleColor
            }
        }
    }
    public var contentColor = UIColor(rgb: 0x42d451) {
        didSet {
            if self.isNodeLoaded {
                if oldValue != self.contentColor {
                    switchView.onTintColor = self.contentColor
                }
            }
        }
    }
    
    private var _isOn: Bool = false
    public var isOn: Bool {
        get {
            return self._isOn
        } set(value) {
            if (value != self._isOn) {
                self._isOn = value
                if self.isNodeLoaded {
                    switchView.setOn(value, animated: false)
                }
            }
        }
    }
    
    override public init() {
        super.init()
        
        self.setViewBlock({
            if #available(iOS 26.0, *) {
                return SystemSwitchNodeView()
            } else if #available(iOS 18.0, *) {
                return LiquidGlassSwitchView()
            } else {
                return SystemSwitchNodeView()
            }
        })
        
        self.clipsToBounds = false
    }
    
    override open func didLoad() {
        super.didLoad()
        
        self.view.isAccessibilityElement = false
        
        switchView.backgroundColor = self.backgroundColor
        switchView.tintColor = self.frameColor
        switchView.onTintColor = self.contentColor
        
        switchView.setOn(self._isOn, animated: false)
        
        switchView.delegate = self
    }
    
    public func setOn(_ value: Bool, animated: Bool) {
        self._isOn = value
        if self.isNodeLoaded {
            switchView.setOn(value, animated: animated)
        }
    }
    
    override open func calculateSizeThatFits(_ constrainedSize: CGSize) -> CGSize {
        if #available(iOS 26.0, *) {
            return CGSize(width: 63.0, height: 28.0)
        } else if #available(iOS 18.0, *) {
            return CGSize(width: 64.0, height: 40.0)
        } else {
            return CGSize(width: 51.0, height: 31.0)
        }
    }
}

// MARK: - SwitchViewDelegate
extension SwitchNode: SwitchViewDelegate {
    public func switchView(_ view: SwitchNodeView, didChangeValue isOn: Bool) {
        self._isOn = isOn
        self.valueUpdated?(isOn)
    }
}
