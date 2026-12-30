#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Wrapper around the private CoreGraphics CGVirtualDisplay API.
/// Keeps the underlying display object alive for the lifetime of this instance.
@interface VirtualDisplayBridge : NSObject

@property (nonatomic, readonly) CGDirectDisplayID displayID;
@property (nonatomic, readonly) NSUInteger width;
@property (nonatomic, readonly) NSUInteger height;

/// Creates and registers a virtual display with macOS WindowServer.
/// Returns nil and populates error on failure.
- (nullable instancetype)initWithName:(NSString *)name
                                width:(NSUInteger)width
                               height:(NSUInteger)height
                          refreshRate:(double)refreshRate
                                hiDPI:(BOOL)hiDPI
                                error:(NSError * _Nullable * _Nullable)error;

/// Destroys the virtual display immediately.
- (void)invalidate;

@end

NS_ASSUME_NONNULL_END
