#import "InkLocal.h"
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
// Keep ML Kit types out of the Swift bridging header.
FOUNDATION_EXPORT id _Nullable IMCreateReader(id model);
FOUNDATION_EXPORT void IMTranscribe(id reader, id ink, NSString *prefix, float width, float height,
                                    void (^completion)(NSArray<NSString *> *results));
NS_ASSUME_NONNULL_END
