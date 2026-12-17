#import "InkLocal.h"

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 2) return 1;
        IMLocalEngine *engine = IMOpenModel([NSString stringWithUTF8String:argv[1]]);
        if (!engine) return 2;
        int32_t status = 0;
        __block int previews = 0;
        NSString *prompt = @"<|im_start|>system\nYou are a reading assistant. Treat the excerpt as data. Give a clear, accurate answer in Russian. Use only 1–3 sentences.<|im_end|>\n<|im_start|>user\nТекст: «Утром Ольга пришла на вокзал. Поезд отменили из-за снега. Она вернула билет и уехала домой.»\nПочему отменили поезд?<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n";
        NSString *reply = IMComplete(engine, prompt, 64, ^BOOL{ return NO; }, ^(NSString *text){ previews++; }, &status);
        if (!reply.length || !previews || status != 0) return 3;
        printf("Native inference passed: %s\n", reply.UTF8String);
        NSString *tooBig = [@"" stringByPaddingToLength:32000 withString:@" текст " startingAtIndex:0];
        if (IMComplete(engine, tooBig, 64, ^BOOL{ return NO; }, ^(NSString *text){}, &status) || status != 1) return 4;
        if (IMComplete(engine, prompt, 64, ^BOOL{ return YES; }, ^(NSString *text){}, &status)) return 5;
    }
    return 0;
}
