#import <UIKit/UIKit.h>

@interface TGPhotoEditorSliderView : UIControl

@property (nonatomic, copy) void(^interactionBegan)(void);
@property (nonatomic, copy) void(^interactionEnded)(void);
@property (nonatomic, copy) void(^reset)(void);

@property (nonatomic, assign) UIInterfaceOrientation interfaceOrientation;

@property (nonatomic, assign) CGFloat lowerBoundValue;
@property (nonatomic, assign) UIColor *lowerBoundTrackColor;

@property (nonatomic, assign) CGFloat minimumValue;
@property (nonatomic, assign) CGFloat maximumValue;

@property (nonatomic, assign) CGFloat startValue;
@property (nonatomic, assign) CGFloat value;
@property (nonatomic, assign) NSInteger minimumUndottedValue;

@property (nonatomic, assign) CGFloat markValue;

@property (nonatomic, assign) BOOL displayEdges;
@property (nonatomic, assign) BOOL useLinesForPositions;
@property (nonatomic, assign) BOOL markPositions;

@property (nonatomic, readonly) BOOL knobStartedDragging;

@property (nonatomic) BOOL limitValueChangedToLatestState;

@property (nonatomic, assign) CGFloat knobPadding;
@property (nonatomic, assign) CGFloat lineSize;
@property (nonatomic, strong) UIColor *backColor;
@property (nonatomic, strong) UIColor *trackColor;
@property (nonatomic, strong) UIColor *startColor;
@property (nonatomic, assign) CGFloat trackCornerRadius;
@property (nonatomic, assign) BOOL bordered;

@property (nonatomic, strong) UIImage *knobImage;
@property (nonatomic, readonly) UIImageView *knobView;

@property (nonatomic, assign) BOOL disableSnapToPositions;
@property (nonatomic, assign) NSInteger positionsCount;
@property (nonatomic, assign) CGFloat dotSize;

@property (nonatomic, assign) BOOL enablePanHandling;
@property (nonatomic, assign) BOOL enableEdgeTap;

- (void)setValue:(CGFloat)value animated:(BOOL)animated;

- (void)increase;
- (void)increaseBy:(CGFloat)delta;

- (void)decrease;
- (void)decreaseBy:(CGFloat)delta;

@end

extern const CGFloat TGPhotoEditorSliderViewMargin;
