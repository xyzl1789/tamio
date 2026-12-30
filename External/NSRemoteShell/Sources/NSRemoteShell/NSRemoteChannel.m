//
//  NSRemoteChannel.m
//  
//
//  Created by Lakr Aream on 2022/2/6.
//

#import "NSRemoteChannel.h"

@interface NSRemoteChannel () {
    char *_readBuffer;
    char *_errorBuffer;
    NSMutableData *_rawWriteQueue;
}

@property (nonatomic, nullable, readwrite, assign) LIBSSH2_SESSION *representedSession;
@property (nonatomic, nullable, readwrite, assign) LIBSSH2_CHANNEL *representedChannel;

@property (nonatomic, nullable, strong) NSRemoteChannelRequestDataBlock requestDataBlock;
@property (nonatomic, nullable, strong) NSRemoteChannelReceiveDataBlock receiveDataBlock;
@property (nonatomic, nullable, copy) NSRemoteChannelRawOutputBlock rawOutputInterceptor;
@property (nonatomic, nullable, strong) NSRemoteChannelContinuationBlock continuationDecisionBlock;
@property (nonatomic, nullable, strong) NSRemoteChannelTerminalSizeBlock requestTerminalSizeBlock;

@property (nonatomic) CGSize currentTerminalSize;

@property (nonatomic, nullable, strong) NSDate *scheduledTermination;
@property (nonatomic, nullable, strong) dispatch_block_t terminationBlock;

@property (nonatomic, readwrite) BOOL channelCompleted;
@property (nonatomic, readwrite) BOOL hasPendingReadData;
@property (nonatomic, readwrite) BOOL hasPendingRawWriteData;
@property (nonatomic, readwrite) BOOL transportFailed;
@property (nonatomic, readwrite, assign) int exitStatus;

@end

@implementation NSRemoteChannel

// MARK: - LIFE CYCLE

- (instancetype)initWithRepresentedSession:(LIBSSH2_SESSION *)representedSession
                     withRepresentedChanel:(LIBSSH2_CHANNEL *)representedChannel
{
    self = [super init];
    if (self) {
        _representedSession = representedSession;
        _representedChannel = representedChannel;
        _channelCompleted = NO;
        _hasPendingReadData = NO;
        _transportFailed = NO;
        _currentTerminalSize = CGSizeMake(0, 0);
        _exitStatus = 0;
        _textEncoding = NSUTF8StringEncoding;
        _readBuffer = NULL;
        _errorBuffer = NULL;
        _rawWriteQueue = [[NSMutableData alloc] init];
    }
    return self;
}

- (void)dealloc {
    NSRLog(@"channel object at %p deallocating", self);
    [self unsafeDisconnectAndPrepareForRelease];
    if (_readBuffer) { free(_readBuffer); _readBuffer = NULL; }
    if (_errorBuffer) { free(_errorBuffer); _errorBuffer = NULL; }
}

// MARK: - SETUP

- (void)onTermination:(dispatch_block_t)terminationHandler {
    self.terminationBlock = terminationHandler;
}

- (void)setRequestDataChain:(NSRemoteChannelRequestDataBlock _Nonnull)requestData {
    self.requestDataBlock = requestData;
}

- (void)setReceivedDataChain:(NSRemoteChannelReceiveDataBlock _Nonnull)receiveData {
    self.receiveDataBlock = receiveData;
}

- (void)setRawOutputInterceptor:(nullable NSRemoteChannelRawOutputBlock)interceptor {
    _rawOutputInterceptor = [interceptor copy];
}

- (void)enqueueRawWriteData:(NSData * _Nonnull)data {
    if (data.length == 0) { return; }
    @synchronized (_rawWriteQueue) {
        [_rawWriteQueue appendData:data];
        self.hasPendingRawWriteData = YES;
    }
}

- (void)setContinuationChain:(NSRemoteChannelContinuationBlock _Nonnull)continuation {
    self.continuationDecisionBlock = continuation;
}

- (void)setTerminalSizeChain:(NSRemoteChannelTerminalSizeBlock _Nonnull)terminalSize {
    self.requestTerminalSizeBlock = terminalSize;
}

- (void)setChannelTimeoutWith:(double)timeoutValueFromNowInSecond {
    if (timeoutValueFromNowInSecond <= 0) {
#if DEBUG
        NSRLog(@"setChannelTimeoutWith was called with negative value or zero, setChannelTimeoutWithScheduled skipped");
#endif
    } else {
        NSDate *schedule = [[NSDate alloc] initWithTimeIntervalSinceNow:timeoutValueFromNowInSecond];
        [self setChannelTimeoutWithScheduled:schedule];
    }
}

- (void)setChannelTimeoutWithScheduled:(NSDate*)timeoutDate {
    self.scheduledTermination = timeoutDate;
}

- (void)setChannelCompleted:(BOOL)channelCompleted {
    if (_channelCompleted != channelCompleted) {
        _channelCompleted = channelCompleted;
        [self unsafeDisconnectAndPrepareForRelease];
    }
}

// MARK: - EXEC

- (BOOL)seatbeltCheckPassed {
    if (!self.representedSession) { self.channelCompleted = YES; return NO; }
    if (!self.representedChannel) { self.channelCompleted = YES; return NO; }
    return YES;
}

- (void)unsafeChannelRead {
    // Reuse per-channel heap buffers across ticks instead of allocating and
    // zeroing 256 KB on every event-loop pass, and drain until EAGAIN (capped
    // per tick so interactive writes and sibling channels stay responsive).
    if (!_readBuffer) {
        _readBuffer = (char *)malloc(BUFFER_SIZE);
    }
    if (!_errorBuffer) {
        _errorBuffer = (char *)malloc(BUFFER_SIZE);
    }
    if (!_readBuffer || !_errorBuffer) { return; }

    self.hasPendingReadData = NO;
    const size_t maxBytesPerTick = 512 * 1024;
    size_t drained = 0;

    while (drained < maxBytesPerTick) {
        long rcout = libssh2_channel_read(self.representedChannel, _readBuffer, BUFFER_SIZE);
        long rcerr = libssh2_channel_read_stderr(self.representedChannel, _errorBuffer, BUFFER_SIZE);
        BOOL gotData = NO;

        if (rcout > 0) {
            gotData = YES;
            drained += (size_t)rcout;
            BOOL consumed = NO;
            if (self.rawOutputInterceptor) {
                NSData *raw = [NSData dataWithBytes:_readBuffer length:(NSUInteger)rcout];
                consumed = self.rawOutputInterceptor(raw);
            }
            if (!consumed) {
                NSStringEncoding encoding = (NSStringEncoding)self.textEncoding;
                NSString *read = [[NSString alloc] initWithBytes:_readBuffer length:(NSUInteger)rcout encoding:encoding];
                if (!read && encoding != NSUTF8StringEncoding) {
                    read = [[NSString alloc] initWithBytes:_readBuffer length:(NSUInteger)rcout encoding:NSUTF8StringEncoding];
                }
                if (!read) {
                    // a chunk holding invalid or split multibyte bytes must not be dropped nor passed as nil
                    read = [[NSString alloc] initWithBytes:_readBuffer length:(NSUInteger)rcout encoding:NSISOLatin1StringEncoding];
                }
                if (read && self.receiveDataBlock) {
                    self.receiveDataBlock(read);
                }
            }
        }
        if (rcerr > 0) {
            gotData = YES;
            drained += (size_t)rcerr;
            NSStringEncoding encoding = (NSStringEncoding)self.textEncoding;
            NSString *read = [[NSString alloc] initWithBytes:_errorBuffer length:(NSUInteger)rcerr encoding:encoding];
            if (!read && encoding != NSUTF8StringEncoding) {
                read = [[NSString alloc] initWithBytes:_errorBuffer length:(NSUInteger)rcerr encoding:NSUTF8StringEncoding];
            }
            if (!read) {
                read = [[NSString alloc] initWithBytes:_errorBuffer length:(NSUInteger)rcerr encoding:NSISOLatin1StringEncoding];
            }
            if (read && self.receiveDataBlock) {
                self.receiveDataBlock(read);
            }
        }

        if ((rcout < 0 && rcout != LIBSSH2_ERROR_EAGAIN) || (rcerr < 0 && rcerr != LIBSSH2_ERROR_EAGAIN)) {
            self.transportFailed = YES;
            break;
        }
        if (!gotData) {
            break;
        }
        if (drained >= maxBytesPerTick) {
            self.hasPendingReadData = YES;
            break;
        }
    }
}

- (void)unsafeChannelWrite {
    // Flush queued raw binary payloads (e.g. Zmodem frames) in bounded slices so
    // the event loop keeps draining remote responses (ZRPOS/ZACK/CAN).
    NSData *rawChunk = nil;
    @synchronized (_rawWriteQueue) {
        if (_rawWriteQueue.length > 0) {
            NSUInteger sliceLen = MIN(_rawWriteQueue.length, (NSUInteger)(32 * 1024));
            rawChunk = [_rawWriteQueue subdataWithRange:NSMakeRange(0, sliceLen)];
            [_rawWriteQueue replaceBytesInRange:NSMakeRange(0, sliceLen) withBytes:NULL length:0];
            self.hasPendingRawWriteData = (_rawWriteQueue.length > 0);
        } else {
            self.hasPendingRawWriteData = NO;
        }
    }
    if (rawChunk.length > 0) {
        const char *bytes = (const char *)rawChunk.bytes;
        NSUInteger total = rawChunk.length;
        NSUInteger offset = 0;
        while (offset < total) {
            if ([self unsafeChannelShouldTerminate]) { break; }
            long rc = libssh2_channel_write(self.representedChannel, bytes + offset, total - offset);
            if (rc == LIBSSH2_ERROR_EAGAIN) {
                usleep(LIBSSH2_CONTINUE_EAGAIN_WAIT);
                continue;
            }
            if (rc < 0) {
                NSRLog(@"error occurred during raw write, consider terminated channel");
                self.transportFailed = YES;
                return;
            }
            if (rc == 0) { break; }
            offset += (NSUInteger)rc;
        }
        return;
    }

    if (!self.requestDataBlock) {
        return;
    }
    NSString *requestedBuffer = self.requestDataBlock();
    if (!requestedBuffer || [requestedBuffer length] < 1) {
        return;
    }
    NSStringEncoding encoding = (NSStringEncoding)self.textEncoding;
    NSData *data = [requestedBuffer dataUsingEncoding:encoding];
    if (!data && encoding != NSUTF8StringEncoding) {
        data = [requestedBuffer dataUsingEncoding:NSUTF8StringEncoding];
    }
    if (!data || [data length] < 1) {
        NSRLog(@"error occurred during message encode, ignoring empty data");
        return;
    }
    const char *bytes = (const char *)[data bytes];
    NSUInteger total = [data length];
    NSUInteger offset = 0;
    while (offset < total) {
        if ([self unsafeChannelShouldTerminate]) {
            break;
        }
        // Actual number of bytes written or negative on failure.
        long rc = libssh2_channel_write(self.representedChannel, bytes + offset, total - offset);
        if (rc == LIBSSH2_ERROR_EAGAIN) {
            usleep(LIBSSH2_CONTINUE_EAGAIN_WAIT);
            continue;
        }
        if (rc < 0) {
            NSRLog(@"error occurred during message write, consider terminated channel");
            self.transportFailed = YES;
            break;
        }
        if (rc == 0) {
            break;
        }
        offset += (NSUInteger)rc;
    }
}

- (BOOL)unsafeChannelShouldTerminate {
    do {
        if (self.scheduledTermination && [self.scheduledTermination timeIntervalSinceNow] < 0) {
            NSRLog(@"channel terminating due to timeout schedule");
            break;
        }
        if (self.continuationDecisionBlock && !self.continuationDecisionBlock()) {
            break;
        }
        long rc = libssh2_channel_eof(self.representedChannel);
        if (rc == 1) {
            break;
        }
        if (rc < 0 && rc != LIBSSH2_ERROR_EAGAIN) {
            break;
        }
        return NO;
    } while (0);
    self.channelCompleted = YES;
    return YES;
}

- (void)unsafeChannelTerminalSizeUpdate {
    // may called from outside
    if (![self seatbeltCheckPassed]) { return; }
    if (!self.requestTerminalSizeBlock) {
        return;
    }
    CGSize targetSize = self.requestTerminalSizeBlock();
    if (CGSizeEqualToSize(targetSize, self.currentTerminalSize)) {
        return;
    }
    // a wedged channel must not stall the loop here; giving up leaves
    // currentTerminalSize stale so a later tick retries the resize
    NSDate *resizeDeadline = [[NSDate alloc] initWithTimeIntervalSinceNow:LIBSSH2_CHANNEL_EAGAIN_TIMEOUT];
    while (true) {
        if ([resizeDeadline timeIntervalSinceNow] < 0) { return; }
        long rc = libssh2_channel_request_pty_size(self.representedChannel,
                                                   targetSize.width,
                                                   targetSize.height);
        if (rc == LIBSSH2_ERROR_EAGAIN) {
            usleep(LIBSSH2_CONTINUE_EAGAIN_WAIT);
            continue;
        }
        // don't check error here?
        break;
    }
    self.currentTerminalSize = targetSize;
}

- (BOOL)hasPendingIO {
    return self.hasPendingReadData || self.hasPendingRawWriteData;
}

- (void)unsafeCallNonblockingOperations {
    if (self.channelCompleted) { return; }
    if (![self seatbeltCheckPassed]) { return; }
    [self unsafeChannelRead];
    if (self.transportFailed) { return; }
    [self unsafeChannelTerminalSizeUpdate];
    [self unsafeChannelWrite];
    if (self.transportFailed) { return; }
    [self unsafeChannelShouldTerminate];
}

- (BOOL)unsafeInsanityCheckAndReturnDidSuccess {
    do {
        if (self.channelCompleted) { break; }
        if (![self seatbeltCheckPassed]) { break; }
        return YES;
    } while (0);
    return NO;
}

- (void)unsafeDisconnectAndPrepareForRelease {
    if (!self.channelCompleted) { self.channelCompleted = YES; }
    if (!self.representedSession) { return; }
    if (!self.representedChannel) { return; }
    LIBSSH2_CHANNEL *channel = self.representedChannel;
    self.representedChannel = NULL;
    self.representedSession = NULL;
    NSDate *channelTeardownDeadline = [[NSDate alloc] initWithTimeIntervalSinceNow:LIBSSH2_CHANNEL_EAGAIN_TIMEOUT];
    while (libssh2_channel_send_eof(channel) == LIBSSH2_ERROR_EAGAIN) {
        if ([channelTeardownDeadline timeIntervalSinceNow] < 0) { break; }
        usleep(LIBSSH2_CONTINUE_EAGAIN_WAIT);
    }
    while (libssh2_channel_close(channel) == LIBSSH2_ERROR_EAGAIN) {
        if ([channelTeardownDeadline timeIntervalSinceNow] < 0) { break; }
        usleep(LIBSSH2_CONTINUE_EAGAIN_WAIT);
    }
    while (libssh2_channel_wait_closed(channel) == LIBSSH2_ERROR_EAGAIN) {
        if ([channelTeardownDeadline timeIntervalSinceNow] < 0) { break; }
        usleep(LIBSSH2_CONTINUE_EAGAIN_WAIT);
    }
    int es = libssh2_channel_get_exit_status(channel);
    NSRLog(@"channel get exit status returns: %d", es);
    self.exitStatus = es;
    while (libssh2_channel_free(channel) == LIBSSH2_ERROR_EAGAIN) {
        if ([channelTeardownDeadline timeIntervalSinceNow] < 0) { break; }
        usleep(LIBSSH2_CONTINUE_EAGAIN_WAIT);
    }
    if (self.terminationBlock) { self.terminationBlock(); }
    self.terminationBlock = NULL;
}

@end
