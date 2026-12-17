#import "InkRecognition.h"
#import <MLKitDigitalInkRecognition/MLKitDigitalInkRecognition.h>

// Swift throws can't recover an Objective-C exception during SDK setup.
// Keep the boundary narrow. Never propagate a partial transcript.
id IMCreateReader(id model) {
    @try {
        MLKDigitalInkRecognizerOptions *options =
            [[MLKDigitalInkRecognizerOptions alloc] initWithModel:model];
        options.maxResultCount = 5;
        return [MLKDigitalInkRecognizer digitalInkRecognizerWithOptions:options];
    } @catch (NSException *exception) {
        return nil;
    }
}

void IMTranscribe(id reader, id ink, NSString *prefix, float width, float height,
                  void (^completion)(NSArray<NSString *> *results)) {
    // All completion paths are serialized, including late callbacks after a timeout.
    __block void (^pending)(NSArray<NSString *> *) = [completion copy];
    void (^finish)(NSArray<NSString *> *) = ^(NSArray<NSString *> *values) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!pending) return;
            void (^callback)(NSArray<NSString *> *) = pending;
            pending = nil;
            callback(values);
        });
    };
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC),dispatch_get_main_queue(),^{
        if (pending) finish(@[]);
    });
    @try {
        MLKDigitalInkRecognizer *engine = reader;
        MLKDigitalInkRecognizerCallback callback = ^(MLKDigitalInkRecognitionResult *result, NSError *error) {
            @try {
                NSMutableArray<NSString *> *words = [NSMutableArray array];
                if (!error) {
                    for (MLKDigitalInkRecognitionCandidate *item in result.candidates) {
                        NSString *text = [item text];
                        if ([text isKindOfClass:NSString.class] && text.length > 0) [words addObject:text];
                    }
                }
                finish([words copy]);
            } @catch (NSException *exception) {
                finish(@[]);
            }
        };
        // ML Kit 8.0.0 calls strlen on preContext.UTF8String in its worker.
        // Never omit the context or pass nil, even for the first word.
        MLKWritingArea *area = [[MLKWritingArea alloc] initWithWidth:width height:height];
        MLKDigitalInkRecognitionContext *context =
            [[MLKDigitalInkRecognitionContext alloc] initWithPreContext:prefix.length ? prefix : @" " writingArea:area];
        if (!context.preContext.UTF8String) { finish(@[]); return; }
        [engine recognizeInk:ink context:context completion:callback];
    } @catch (NSException *exception) {
        finish(@[]);
    }
}
