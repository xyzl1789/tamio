//
//  NSRemoteChannel.h
//  
//
//  Created by Lakr Aream on 2022/2/6.
//

#import <Foundation/Foundation.h>

#import "GenericHeaders.h"
#import "NSRemoteShell.h"

NS_ASSUME_NONNULL_BEGIN

@interface NSRemoteChannel : NSObject <NSRemoteOperableObject>

typedef NSString* _Nonnull (^NSRemoteChannelRequestDataBlock)(void);
typedef void (^NSRemoteChannelReceiveDataBlock)(NSString *);
typedef BOOL (^NSRemoteChannelRawOutputBlock)(NSData *);
typedef BOOL (^NSRemoteChannelContinuationBlock)(void);
typedef CGSize (^NSRemoteChannelTerminalSizeBlock)(void);

@property (nonatomic, nullable, readonly, assign) LIBSSH2_SESSION *representedSession;
@property (nonatomic, nullable, readonly, assign) LIBSSH2_CHANNEL *representedChannel;

@property (nonatomic, readonly) BOOL channelCompleted;
@property (nonatomic, readonly) BOOL hasPendingReadData;
@property (nonatomic, readonly) BOOL transportFailed;

@property (nonatomic, readonly, assign) int exitStatus;
@property (atomic, assign) NSUInteger textEncoding;

- (instancetype)initWithRepresentedSession:(LIBSSH2_SESSION*)representedSession
                     withRepresentedChanel:(LIBSSH2_CHANNEL*)representedChannel;

- (void)onTermination:(dispatch_block_t)terminationHandler;

- (void)setRequestDataChain:(NSRemoteChannelRequestDataBlock _Nonnull)requestData;
- (void)setReceivedDataChain:(NSRemoteChannelReceiveDataBlock _Nonnull)receiveData;
- (void)setRawOutputInterceptor:(nullable NSRemoteChannelRawOutputBlock)interceptor;
- (void)enqueueRawWriteData:(NSData * _Nonnull)data;
- (void)setContinuationChain:(NSRemoteChannelContinuationBlock _Nonnull)continuation;
- (void)setTerminalSizeChain:(NSRemoteChannelTerminalSizeBlock _Nonnull)terminalSize;

- (void)setChannelTimeoutWith:(double)timeoutValueFromNowInSecond;
- (void)setChannelTimeoutWithScheduled:(NSDate*)timeoutDate;

- (void)unsafeChannelTerminalSizeUpdate;

- (void)unsafeCallNonblockingOperations;
- (BOOL)unsafeInsanityCheckAndReturnDidSuccess;
- (void)unsafeDisconnectAndPrepareForRelease;

@end

NS_ASSUME_NONNULL_END
