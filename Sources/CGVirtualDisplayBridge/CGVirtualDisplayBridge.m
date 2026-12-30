#import "CGVirtualDisplayBridge.h"
#import <objc/message.h>

@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(NSUInteger)width
                       height:(NSUInteger)height
                  refreshRate:(CGFloat)refreshRate;
@end

@interface CGVirtualDisplaySettings : NSObject
@property (nonatomic) unsigned int hiDPI;
@property (nonatomic, retain) NSArray<CGVirtualDisplayMode *> *modes;
@end

@interface CGVirtualDisplayDescriptor : NSObject
@property (nonatomic, retain) dispatch_queue_t queue;
@property (nonatomic, retain) NSString *name;
@property (nonatomic) CGSize sizeInMillimeters;
@property (nonatomic) unsigned int maxPixelsWide;
@property (nonatomic) unsigned int maxPixelsHigh;
@property (nonatomic) CGPoint redPrimary;
@property (nonatomic) CGPoint greenPrimary;
@property (nonatomic) CGPoint bluePrimary;
@property (nonatomic) CGPoint whitePoint;
@property (nonatomic) unsigned int productID;
@property (nonatomic) unsigned int vendorID;
@property (nonatomic) unsigned int serialNum;
@end

@interface CGVirtualDisplay : NSObject
@property (nonatomic, readonly) CGDirectDisplayID displayID;
- (nullable instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)descriptor;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)settings;
@end

static NSString * const kBridgeErrorDomain = @"VirtualDisplayBridge";

@interface VirtualDisplayBridge ()
@property (nonatomic, strong, nullable) id virtualDisplay;
@property (nonatomic, readwrite) CGDirectDisplayID displayID;
@property (nonatomic, readwrite) NSUInteger width;
@property (nonatomic, readwrite) NSUInteger height;
@end

@implementation VirtualDisplayBridge

- (nullable instancetype)initWithName:(NSString *)name
                                width:(NSUInteger)width
                               height:(NSUInteger)height
                          refreshRate:(double)refreshRate
                                hiDPI:(BOOL)hiDPI
                                error:(NSError * _Nullable * _Nullable)error {
    self = [super init];
    if (!self) {
        return nil;
    }

    Class descriptorClass = NSClassFromString(@"CGVirtualDisplayDescriptor");
    Class displayClass = NSClassFromString(@"CGVirtualDisplay");
    Class settingsClass = NSClassFromString(@"CGVirtualDisplaySettings");
    Class modeClass = NSClassFromString(@"CGVirtualDisplayMode");

    if (!descriptorClass || !displayClass || !settingsClass || !modeClass) {
        if (error) {
            *error = [NSError errorWithDomain:kBridgeErrorDomain
                                         code:1
                                     userInfo:@{NSLocalizedDescriptionKey: @"CGVirtualDisplay private API is unavailable on this macOS version."}];
        }
        return nil;
    }

    CGVirtualDisplayDescriptor *descriptor = [[descriptorClass alloc] init];
    descriptor.queue = dispatch_get_main_queue();
    descriptor.name = name;
    // Physical size approximation matching iPad Air 2 (9.7-inch 4:3 panel: ~197mm x 148mm).
    descriptor.sizeInMillimeters = CGSizeMake(197.0, 148.0);
    descriptor.maxPixelsWide = (unsigned int)(hiDPI ? width * 2 : width);
    descriptor.maxPixelsHigh = (unsigned int)(hiDPI ? height * 2 : height);
    // Standard sRGB chromaticity primaries and D65 white point.
    descriptor.redPrimary = CGPointMake(0.6400, 0.3300);
    descriptor.greenPrimary = CGPointMake(0.3000, 0.6000);
    descriptor.bluePrimary = CGPointMake(0.1500, 0.0600);
    descriptor.whitePoint = CGPointMake(0.3127, 0.3290);
    descriptor.vendorID = 0x1234;
    descriptor.productID = 0x5678;
    descriptor.serialNum = 0x0001;

    CGVirtualDisplay *display = [[displayClass alloc] initWithDescriptor:descriptor];
    if (!display || display.displayID == kCGNullDirectDisplay) {
        if (error) {
            *error = [NSError errorWithDomain:kBridgeErrorDomain
                                         code:2
                                     userInfo:@{NSLocalizedDescriptionKey: @"Failed to initialize CGVirtualDisplay."}];
        }
        return nil;
    }

    CGVirtualDisplayMode *mode = [[modeClass alloc] initWithWidth:width
                                                           height:height
                                                      refreshRate:refreshRate];
    CGVirtualDisplaySettings *settings = [[settingsClass alloc] init];
    settings.hiDPI = hiDPI ? 1 : 0;
    settings.modes = @[mode];

    if (![display applySettings:settings]) {
        if (error) {
            *error = [NSError errorWithDomain:kBridgeErrorDomain
                                         code:3
                                     userInfo:@{NSLocalizedDescriptionKey: @"Failed to apply CGVirtualDisplay settings."}];
        }
        return nil;
    }

    _virtualDisplay = display;
    _displayID = display.displayID;
    _width = width;
    _height = height;
    return self;
}

- (void)invalidate {
    _virtualDisplay = nil;
    _displayID = kCGNullDirectDisplay;
}

- (void)dealloc {
    [self invalidate];
}

@end
