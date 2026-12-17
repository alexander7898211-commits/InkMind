#import "InkLocal.h"
#import <llama/llama.h>

enum { IMWindow = 2048, IMBatchSize = 96 };

@interface IMLocalEngine ()
@property(nonatomic, readonly) struct llama_model *model;
- (instancetype)initWithModel:(struct llama_model *)model;
@end

@implementation IMLocalEngine
- (instancetype)initWithModel:(struct llama_model *)model {
    self = [super init];
    if (self) _model = model;
    return self;
}
- (void)dealloc {
    if (_model) llama_model_free(_model);
}
@end

IMLocalEngine *IMOpenModel(NSString *path) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{ llama_backend_init(); });
    struct llama_model_params options = llama_model_default_params();
    options.load_mode = LLAMA_LOAD_MODE_MMAP;
    options.n_gpu_layers = 0;
    options.use_extra_bufts = false;
    struct llama_model *model = llama_model_load_from_file(path.fileSystemRepresentation, options);
    return model ? [[IMLocalEngine alloc] initWithModel:model] : nil;
}

// Explicit positions keep the recurrent state of hybrid models in sequence order.
// Only request logits for the last token of a batch.
static bool IMDecode(struct llama_context *ctx, struct llama_batch_ext *batch,
                     llama_token *tokens, int32_t count, int32_t start) {
    llama_batch_ext_clear(batch);
    for (int32_t i = 0; i < count; ++i) {
        llama_pos pos[] = { start + i, start + i, start + i, 0 };
        int32_t idx = llama_batch_ext_add_token(batch, 0, tokens[i]);
        if (idx < 0 || !llama_batch_ext_set_pos(batch, idx, pos)
            || !llama_batch_ext_set_output_logits(batch, idx, i == count - 1)) return false;
    }
    return llama_process(ctx, LLAMA_PROCESS_TYPE_DECODE, batch) == 0;
}

static NSString *IMSample(struct llama_context *ctx, const struct llama_vocab *vocab,
                          struct llama_batch_ext *batch, struct llama_sampler *sampler,
                          llama_token *tokens, int32_t length, int32_t limit,
                          BOOL (^stop)(void), void (^progress)(NSString *), int32_t *status) {
    for (int32_t start = 0; start < length; start += IMBatchSize) {
        if (stop()) return nil;
        if (!IMDecode(ctx, batch, tokens + start, MIN(IMBatchSize, length - start), start)) return nil;
    }
    NSMutableData *bytes = [NSMutableData data];
    NSString *last = nil;
    NSTimeInterval next = 0;
    for (int32_t i = 0; i < limit; ++i) {
        if (stop()) return nil;
        llama_token token = llama_sampler_sample(sampler, ctx, -1);
        if (token == LLAMA_TOKEN_NULL) return nil;
        if (llama_vocab_is_eog(vocab, token)) break;
        char buf[1024];
        int32_t n = llama_token_to_piece(vocab, token, buf, sizeof(buf), 0, false);
        if (n < 0) return nil;
        [bytes appendBytes:buf length:n];
        // A Cyrillic character may span several tokens. Skip incomplete UTF-8 previews.
        NSString *text = [[NSString alloc] initWithData:bytes encoding:NSUTF8StringEncoding];
        if (text) {
            last = text;
            NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
            if (now >= next && text.length > 0) {
                progress(text);
                next = now + 0.35;
            }
        }
        if (i + 1 == limit) { *status = 2; break; }
        if (!IMDecode(ctx, batch, &token, 1, length + i)) return nil;
    }
    return last;
}

NSString *IMComplete(IMLocalEngine *engine, NSString *prompt, int32_t limit,
                     BOOL (^stop)(void), void (^progress)(NSString *), int32_t *status) {
    *status = 0;
    const struct llama_vocab *vocab = llama_model_get_vocab(engine.model);
    if (!vocab || limit < 1 || limit > 512 || stop()) return nil;
    llama_token tokens[IMWindow];
    NSData *utf8 = [prompt dataUsingEncoding:NSUTF8StringEncoding];
    if (utf8.length > 65536) { *status = 1; return nil; }
    int32_t length = llama_tokenize(vocab, utf8.bytes, (int32_t)utf8.length, tokens, IMWindow, false, true);
    if (length <= 0 || length > IMWindow - limit) { *status = 1; return nil; }

    struct llama_context_params options = llama_context_default_params();
    options.n_ctx = IMWindow;
    options.n_batch = options.n_ubatch = IMBatchSize;
    options.n_threads = options.n_threads_batch = 2;
    options.offload_kqv = false;
    options.op_offload = false;
    struct llama_context *ctx = llama_init_from_model(engine.model, options);
    if (!ctx) return nil;
    struct llama_batch_ext *batch = llama_batch_ext_init(ctx);
    struct llama_sampler *sampler = llama_sampler_chain_init(llama_sampler_chain_default_params());
    NSString *reply = nil;
    if (sampler && batch) {
        llama_sampler_chain_add(sampler, llama_sampler_init_top_k(20));
        llama_sampler_chain_add(sampler, llama_sampler_init_penalties(llama_vocab_n_tokens(vocab), 64, 1.10f, 0, 0));
        llama_sampler_chain_add(sampler, llama_sampler_init_greedy());
        reply = IMSample(ctx, vocab, batch, sampler, tokens, length, limit, stop, progress, status);
    }
    if (sampler) llama_sampler_free(sampler);
    if (batch) llama_batch_ext_free(batch);
    llama_free(ctx);
    return reply;
}
