#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
// The actor owns this handle. No llama types cross the Swift bridge.
@interface IMLocalEngine : NSObject
- (instancetype)init NS_UNAVAILABLE;
@end

FOUNDATION_EXPORT IMLocalEngine * _Nullable IMOpenModel(NSString *path);
FOUNDATION_EXPORT NSString * _Nullable IMComplete(IMLocalEngine *engine, NSString *prompt, int32_t limit,
    BOOL (^stop)(void), void (^progress)(NSString *text), int32_t *status);
NS_ASSUME_NONNULL_END
