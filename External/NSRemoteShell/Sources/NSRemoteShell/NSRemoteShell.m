//
//  NSRemoteShell.m
//
//
//  Created by Lakr Aream on 2022/2/4.
//

#import "NSRemoteShell.h"

#import "TSEventLoop.h"

#import "NSRemoteChannel.h"
#import "NSLocalForward.h"
#import "NSDynamicForward.h"
#import "NSRemoteForward.h"
#import "NSRemoteChannelSocketPair.h"

#import "GenericHeaders.h"
#import "GenericNetworking.h"
#import <fcntl.h>

#import "Constructor.h"

@interface NSRemoteShell ()

@property (nonatomic, readwrite, assign) BOOL destroyed;

@property (nonatomic, readonly, nonnull, strong) TSEventLoop *associatedLoop;

@property (nonatomic, readwrite, nonnull, strong) NSString *remoteHost;
@property (nonatomic, readwrite, nonnull, strong) NSNumber *remotePort;
@property (nonatomic, readwrite, nonnull, strong) NSNumber *operationTimeout;
@property (nonatomic, readwrite, nullable, copy) NSString *proxyCommand;
@property (nonatomic, readwrite, assign) int preconnectedTunnelSocket;
@property (nonatomic, readwrite, nullable, strong) NSRemoteShell *ownedParentShell;

@property (nonatomic, readwrite, nullable, strong) NSString *resolvedRemoteIpAddress;
@property (nonatomic, readwrite, nullable, strong) NSString *remoteBanner;
@property (nonatomic, readwrite, nullable, strong) NSString *remoteFingerPrint;
@property (nonatomic, readwrite, nullable, strong) NSString *lastError;
@property (nonatomic, readwrite, nullable, strong) NSString *lastFileTransferError;

@property (nonatomic, readwrite, getter=isConnected) BOOL connected;
@property (nonatomic, readwrite, getter=isConnectedFileTransfer) BOOL connectedFileTransfer;
@property (nonatomic, readwrite, getter=isAuthenticated) BOOL authenticated;
@property (nonatomic, readwrite, getter=isPrivilegedFileTransfer) BOOL privilegedFileTransfer;

@property (nonatomic, readwrite, assign) int associatedSocket;
@property (nonatomic, readwrite, nullable, assign) LIBSSH2_SESSION *associatedSession;
@property (nonatomic, readwrite, nullable, assign) LIBSSH2_SFTP *associatedFileTransfer;
@property (nonatomic, readwrite, nullable, strong) dispatch_source_t associatedSocketSource;
@property (nonatomic, readwrite, assign) BOOL socketSourceSuspended;
@property (nonatomic, readonly, nonnull, strong) NSLock *socketSourceLock;
@property (nonatomic, readwrite, assign) BOOL activityActive;
@property (nonatomic, readonly, nonnull, strong) NSLock *activityLock;

@property (nonatomic, readwrite, nonnull, strong) NSMutableArray<id<NSRemoteOperableObject>> *operableObjects;
@property (nonatomic, readwrite, nonnull, strong) NSMutableArray *requestInvokations;
@property (nonatomic, readwrite, nonnull, strong) NSLock *requestLoopLock;
@property (nonatomic, readonly, nonnull, strong) NSLock *socketLock;

@property (nonatomic, readwrite, assign) unsigned keepAliveAttampt;
@property (nonatomic, readwrite, nullable, strong) NSDate *keepAliveLastAttampt;
@property (nonatomic, readwrite, nullable, strong) NSDate *keepAliveLastSuccessAttampt;
@property (nonatomic, readwrite, nullable, weak) NSRemoteChannel *activeShellChannel;

@end

@implementation NSRemoteShell

static NSRemoteShellHostKeyVerifier sharedHostKeyVerifier;

+ (NSRemoteShellHostKeyVerifier)hostKeyVerifier {
    @synchronized ([NSRemoteShell class]) {
        return sharedHostKeyVerifier;
    }
}

+ (void)setHostKeyVerifier:(NSRemoteShellHostKeyVerifier)hostKeyVerifier {
    @synchronized ([NSRemoteShell class]) {
        sharedHostKeyVerifier = [hostKeyVerifier copy];
    }
}

static NSRemoteShellHostKeyPreference sharedHostKeyPreference;

+ (NSRemoteShellHostKeyPreference)hostKeyPreference {
    @synchronized ([NSRemoteShell class]) {
        return sharedHostKeyPreference;
    }
}

+ (void)setHostKeyPreference:(NSRemoteShellHostKeyPreference)hostKeyPreference {
    @synchronized ([NSRemoteShell class]) {
        sharedHostKeyPreference = [hostKeyPreference copy];
    }
}

static NSString *NSRemoteShellHostKeyTypeName(int type) {
    switch (type) {
        case LIBSSH2_HOSTKEY_TYPE_RSA: return @"ssh-rsa";
        case LIBSSH2_HOSTKEY_TYPE_DSS: return @"ssh-dss";
        case LIBSSH2_HOSTKEY_TYPE_ECDSA_256: return @"ecdsa-sha2-nistp256";
        case LIBSSH2_HOSTKEY_TYPE_ECDSA_384: return @"ecdsa-sha2-nistp384";
        case LIBSSH2_HOSTKEY_TYPE_ECDSA_521: return @"ecdsa-sha2-nistp521";
        case LIBSSH2_HOSTKEY_TYPE_ED25519: return @"ssh-ed25519";
        default: return @"unknown";
    }
}

/// Waits for the session socket to become readable/writable per libssh2's
/// block directions instead of busy-sleeping, waking immediately on data or
/// socket shutdown while bounding each slice so cancellation stays responsive.
static void NSRWaitForSessionSocket(LIBSSH2_SESSION * _Nullable session,
                                    int sock,
                                    NSDate * _Nullable deadline,
                                    int maxWaitMs)
{
    if (sock <= 0) {
        usleep(LIBSSH2_CONTINUE_EAGAIN_WAIT);
        return;
    }
    int timeoutMs = maxWaitMs > 0 ? maxWaitMs : 50;
    if (deadline) {
        NSTimeInterval remaining = [deadline timeIntervalSinceNow];
        if (remaining <= 0) { return; }
        int remMs = (int)(remaining * 1000.0);
        if (remMs < 1) { remMs = 1; }
        if (remMs < timeoutMs) { timeoutMs = remMs; }
    }
    int dir = session ? libssh2_session_block_directions(session) : 0;
    short events = 0;
    if (dir & LIBSSH2_SESSION_BLOCK_INBOUND) { events |= POLLIN; }
    if (dir & LIBSSH2_SESSION_BLOCK_OUTBOUND) { events |= POLLOUT; }
    if (events == 0) {
        usleep(LIBSSH2_CONTINUE_EAGAIN_WAIT);
        return;
    }
    struct pollfd pfd;
    pfd.fd = sock;
    pfd.events = events;
    pfd.revents = 0;
    int rc = poll(&pfd, 1, timeoutMs);
    if (rc < 0 && errno != EINTR) {
        usleep(LIBSSH2_CONTINUE_EAGAIN_WAIT);
    }
}

#pragma mark init

- (instancetype)init {
    self = [super init];
    
    if (self) {
        _destroyed = NO;
        _associatedLoop = [[TSEventLoop alloc] initWithParent:self];
        _remoteHost = @"";
        _remotePort = @(22);
        _operationTimeout = @(8);
        _textEncoding = NSUTF8StringEncoding;
        _proxyCommand = NULL;
        _connected = NO;
        _connectedFileTransfer = NO;
        _privilegedFileTransfer = NO;
        _authenticated = NO;
        _resolvedRemoteIpAddress = NULL;
        _lastError = NULL;
        _associatedSocket = 0;
        _associatedSession = NULL;
        _associatedFileTransfer = NULL;
        _operableObjects = [[NSMutableArray alloc] init];
        _requestInvokations = [[NSMutableArray alloc] init];
        _requestLoopLock = [[NSLock alloc] init];
        _socketLock = [[NSLock alloc] init];
        _socketSourceSuspended = NO;
        _socketSourceLock = [[NSLock alloc] init];
        _activityActive = NO;
        _activityLock = [[NSLock alloc] init];
    }
    
    return self;
}

- (void)updateActivityAssertionActive:(BOOL)active {
    BOOL shouldBegin = NO;
    BOOL shouldEnd = NO;
    [self.activityLock lock];
    if (active && !self.activityActive) {
        self.activityActive = YES;
        shouldBegin = YES;
    } else if (!active && self.activityActive) {
        self.activityActive = NO;
        shouldEnd = YES;
    }
    [self.activityLock unlock];
    if (shouldBegin) {
        nsremoteshell_activity_begin();
    } else if (shouldEnd) {
        nsremoteshell_activity_end();
    }
}

- (void)suspendAssociatedSocketSourceIfNeeded {
    [self.socketSourceLock lock];
    if (self.associatedSocketSource && !self.socketSourceSuspended) {
        dispatch_suspend(self.associatedSocketSource);
        self.socketSourceSuspended = YES;
    }
    [self.socketSourceLock unlock];
}

- (void)resumeAssociatedSocketSourceIfNeeded {
    [self.socketSourceLock lock];
    if (self.associatedSocketSource && self.socketSourceSuspended) {
        self.socketSourceSuspended = NO;
        dispatch_resume(self.associatedSocketSource);
    }
    [self.socketSourceLock unlock];
}

- (void)cancelAssociatedSocketSource {
    dispatch_source_t src = nil;
    BOOL wasSuspended = NO;
    [self.socketSourceLock lock];
    src = self.associatedSocketSource;
    wasSuspended = self.socketSourceSuspended;
    self.associatedSocketSource = nil;
    self.socketSourceSuspended = NO;
    [self.socketSourceLock unlock];
    if (src) {
        dispatch_source_cancel(src);
        if (wasSuspended) {
            dispatch_resume(src);
        }
    }
}

- (void)shutdownActiveSocketForCancel {
    [self.socketLock lock];
    int sock = self.associatedSocket;
    if (sock > 0) {
        shutdown(sock, SHUT_RDWR);
    }
    [self.socketLock unlock];
}

- (void)dealloc {
    self.destroyed = YES;
    self.connected = NO;
    self.connectedFileTransfer = NO;
    self.authenticated = NO;
    [self shutdownActiveSocketForCancel];
    NSRLog(@"shell object at %p deallocating", self);
    [self.requestLoopLock lock];
    [self unsafeDisconnect];
    [self.associatedLoop destroyLoop];
    [self.requestLoopLock unlock];
    [self updateActivityAssertionActive:NO];
}

- (void)destroyPermanently {
    @synchronized (self) {
        if (self.destroyed) { return; }
        self.destroyed = YES;
    }
    self.connected = NO;
    self.connectedFileTransfer = NO;
    self.authenticated = NO;
    // Interrupt any blocked poll()/libssh2 read/write on the event loop thread
    // immediately so teardown never stalls waiting on a wedged peer.
    [self shutdownActiveSocketForCancel];
    NSRLog(@"shell object at %p destroy permanently", self);
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
        [self.associatedLoop destroyLoop];
        [self.requestLoopLock lock];
        [self unsafeDisconnect];
        // Drain pending invocations outside the lock so waiting callers are
        // unblocked immediately without starting new work (each block checks
        // self.destroyed before acting).
        NSArray<dispatch_block_t> *pending = nil;
        @synchronized (self.requestInvokations) {
            pending = [self.requestInvokations copy];
            [self.requestInvokations removeAllObjects];
        }
        for (dispatch_block_t invocation in pending) {
            if (invocation) { invocation(); }
        }
        // and no more semaphore sitting there in sub channels
        for (id<NSRemoteOperableObject> object in [self.operableObjects copy]) {
            [object unsafeDisconnectAndPrepareForRelease];
        }
        [self.operableObjects removeAllObjects];
        // should cancel any source
        [self unsafeDispatchSourceMakeDecision];
        [self.requestLoopLock unlock];
    });
}

- (instancetype)setupConnectionHost:(NSString*)targetHost {
    @synchronized(self) {
        [self setRemoteHost:targetHost];
    }
    return self;
}

- (instancetype)setupConnectionPort:(NSNumber*)targetPort {
    @synchronized(self) {
        [self setRemotePort:targetPort];
    }
    return self;
}

- (void)updateTextEncoding:(NSUInteger)encoding {
    self.textEncoding = encoding;
    @synchronized (self.requestInvokations) {
        id block = [^{
            for (id<NSRemoteOperableObject> object in [self.operableObjects copy]) {
                if ([(id)object isKindOfClass:[NSRemoteChannel class]]) {
                    ((NSRemoteChannel *)object).textEncoding = encoding;
                }
            }
        } copy];
        [self.requestInvokations addObject:block];
    }
    [self.associatedLoop explicitRequestHandle];
}

- (instancetype)setupProxyCommand:(NSString*)command {
    NSString *trimmed = [command stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    @synchronized(self) {
        self.proxyCommand = trimmed.length > 0 ? trimmed : NULL;
    }
    return self;
}

- (instancetype)setupTunnelSocket:(int)socketDescriptor
                 ownedParentShell:(nullable NSRemoteShell *)parentShell
{
    @synchronized(self) {
        if (self.preconnectedTunnelSocket > 0 && self.preconnectedTunnelSocket != socketDescriptor) {
            close(self.preconnectedTunnelSocket);
        }
        self.preconnectedTunnelSocket = socketDescriptor;
        if (self.ownedParentShell && self.ownedParentShell != parentShell) {
            NSRemoteShell *oldParent = self.ownedParentShell;
            dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                [oldParent requestDisconnectAndWait];
                [oldParent destroyPermanently];
            });
        }
        self.ownedParentShell = parentShell;
    }
    return self;
}

- (int)requestOpenDirectTunnelSocketToHost:(NSString *)targetHost
                                      port:(NSNumber *)targetPort
{
    if (self.destroyed) return -1;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    __block int resultFD = -1;
    @synchronized (self.requestInvokations) {
        id block = [^{
            resultFD = [self unsafeOpenDirectTunnelSocketToHost:targetHost port:targetPort];
            DISPATCH_SEMAPHORE_CHECK_SIGNLE(sem);
        } copy];
        [self.requestInvokations addObject:block];
    }
    [self.associatedLoop explicitRequestHandle];
    MakeDispatchSemaphoreWaitWithTimeout(sem);
    return resultFD;
}

- (instancetype)setupConnectionTimeout:(NSNumber*)timeout {
    if (timeout.doubleValue < 1) {
        NSRLog(@"setting timeout value %@ below 1 is not supported", [timeout stringValue]);
#if DEBUG
        NSRLog(@"for debug purpose, call ivar setter on operationTimeout with a NSNumber");
#endif
        return self;
    }
    @synchronized(self) {
        [self setOperationTimeout:timeout];
    }
    return self;
}

// MARK: - EVENT LOOP

- (void)handleRequestsIfNeeded {
    if (![self.requestLoopLock tryLock]) {
        return;
    }
    // Snapshot and release requestInvokations before running any blocking
    // request (connect, SFTP transfer, etc.) so callers such as
    // requestDisconnectAndWait can enqueue without deadlocking on the array.
    NSArray<dispatch_block_t> *pending = nil;
    @synchronized (self.requestInvokations) {
        if (self.requestInvokations.count > 0) {
            pending = [self.requestInvokations copy];
            [self.requestInvokations removeAllObjects];
        }
    }
    for (dispatch_block_t invocation in pending) {
        if (invocation) { invocation(); }
    }
    [self unsafeKeepAliveCheck];
    [self unsafeDispatchSourceMakeDecision];
    NSMutableArray *newArray = [[NSMutableArray alloc] init];
    BOOL needsImmediatePass = NO;
    BOOL sessionTransportFailed = NO;
    // Written out rather than as a do { } while (0) macro: a `continue`
    // inside one only leaves the do, so every finished channel was kept,
    // with everything it had printed, until the connection closed.
    for (id<NSRemoteOperableObject> object in [self.operableObjects copy]) {
        if (!object) { continue; }
        if (![object unsafeInsanityCheckAndReturnDidSuccess]) {
            [object unsafeDisconnectAndPrepareForRelease];
            continue;
        }
        [object unsafeCallNonblockingOperations];
        if ([(NSObject *)object respondsToSelector:@selector(transportFailed)] && [object transportFailed]) {
            sessionTransportFailed = YES;
            break;
        }
        if (![object unsafeInsanityCheckAndReturnDidSuccess]) {
            [object unsafeDisconnectAndPrepareForRelease];
            continue;
        }
        if ([(NSObject *)object respondsToSelector:@selector(hasPendingIO)] && [object hasPendingIO]) {
            needsImmediatePass = YES;
        }
        [newArray addObject:object];
    }
    if (sessionTransportFailed) {
        // Record libssh2's transport error BEFORE unsafeDisconnect tears down
        // the session and signals waiting channel semaphores, and tear down
        // immediately so the dead readable socket cannot spin kqueue.
        [self unsafeReadLastError];
        [self unsafeDisconnect];
        needsImmediatePass = NO;
    } else {
        self.operableObjects = newArray;
        [self unsafeDispatchSourceMakeDecision];
        [self resumeAssociatedSocketSourceIfNeeded];
        [self unsafeReadLastError];
    }
    [self.requestLoopLock unlock];
    if (needsImmediatePass && !self.destroyed) {
        [self.associatedLoop explicitRequestHandle];
    }
}

- (void)explicitRequestStatusPickup {
    @synchronized (self.associatedLoop) {
        [self.associatedLoop explicitRequestHandle];
    }
}

// MARK: - API

#pragma control

- (void)requestConnectAndWait {
    if (self.destroyed) return;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    @synchronized (self.requestInvokations) {
        id block = [^{
            if (!self.destroyed) {
                [self unsafeConnect];
            }
            DISPATCH_SEMAPHORE_CHECK_SIGNLE(sem);
        } copy];
        [self.requestInvokations addObject:block];
    }
    [self explicitRequestStatusPickup];
    MakeDispatchSemaphoreWaitWithTimeout(sem)
}

- (void)requestDisconnectAndWait {
    if (self.destroyed) return;
    
    /*
     kill these values so we will clean the things up if in fly
     especially for file transfer
     the loop for read and loop for write will check the connectedFileTransfer
     each time before execution io rw
     so we won't wait too much time before f**k up
     */
    self.connected = NO;
    self.connectedFileTransfer = NO;
    self.authenticated = NO;
    
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    @synchronized (self.requestInvokations) {
        id block = [^{
            [self unsafeDisconnect];
            DISPATCH_SEMAPHORE_CHECK_SIGNLE(sem);
        } copy];
        [self.requestInvokations addObject:block];
    }
    [self.associatedLoop explicitRequestHandle];
    // Give a healthy session a brief window to send SSH_MSG_DISCONNECT cleanly;
    // if the event loop is stuck in an in-flight SFTP transfer or wedged read,
    // shut down the socket to unblock it immediately rather than hanging forever.
    if (dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC)) != 0) {
        [self shutdownActiveSocketForCancel];
        dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC));
    }
}

- (BOOL)checkConnectionAlive {
    if (self.destroyed || !self.isConnected || !self.isAuthenticated) {
        return NO;
    }
    [self.socketLock lock];
    int sock = self.associatedSocket;
    if (sock <= 0) {
        [self.socketLock unlock];
        return NO;
    }
    int soError = 0;
    socklen_t soLen = sizeof(soError);
    if (getsockopt(sock, SOL_SOCKET, SO_ERROR, &soError, &soLen) != 0 || soError != 0) {
        [self.socketLock unlock];
        return NO;
    }
    char peekByte = 0;
    ssize_t peek = recv(sock, &peekByte, 1, MSG_PEEK | MSG_DONTWAIT);
    int peekErrno = errno;
    [self.socketLock unlock];
    if (peek == 0 || (peek < 0 && peekErrno != EAGAIN && peekErrno != EWOULDBLOCK && peekErrno != EINTR)) {
        return NO;
    }
    return YES;
}

- (void)authenticateWith:(NSString*)username andPassword:(NSString*)password {
    if (self.destroyed) return;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    @synchronized (self.requestInvokations) {
        id block = [^{
            if (!self.destroyed) {
                [self unsafeAuthenticateWith:username
                                  andPassword:password];
            }
            DISPATCH_SEMAPHORE_CHECK_SIGNLE(sem);
        } copy];
        [self.requestInvokations addObject:block];
    }
    [self.associatedLoop explicitRequestHandle];
    MakeDispatchSemaphoreWaitWithTimeout(sem)
}

- (void)authenticateWith:(NSString*)username andPublicKey:(NSString*)publicKey andPrivateKey:(NSString*)privateKey andPassword:(NSString*)password {
    if (self.destroyed) return;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    @synchronized (self.requestInvokations) {
        id block = [^{
            if (!self.destroyed) {
                [self unsafeAuthenticateWith:username
                                 andPublicKey:publicKey
                                andPrivateKey:privateKey
                                  andPassword:password];
            }
            DISPATCH_SEMAPHORE_CHECK_SIGNLE(sem);
        } copy];
        [self.requestInvokations addObject:block];
    }
    [self.associatedLoop explicitRequestHandle];
    MakeDispatchSemaphoreWaitWithTimeout(sem)
}

- (void)authenticateWith:(NSString*)username withAgentSocket:(NSString*)socketPath publicKey:(NSString*)publicKey {
    if (self.destroyed) return;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    @synchronized (self.requestInvokations) {
        id block = [^{
            if (!self.destroyed) {
                [self unsafeAuthenticateWith:username withAgentSocket:socketPath publicKey:publicKey];
            }
            DISPATCH_SEMAPHORE_CHECK_SIGNLE(sem);
        } copy];
        [self.requestInvokations addObject:block];
    }
    [self.associatedLoop explicitRequestHandle];
    MakeDispatchSemaphoreWaitWithTimeout(sem)
}

- (void)authenticateWithoutCredentials:(NSString*)username {
    if (self.destroyed) return;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    @synchronized (self.requestInvokations) {
        id block = [^{
            if (!self.destroyed) {
                [self unsafeAuthenticateWithoutCredentials:username];
            }
            DISPATCH_SEMAPHORE_CHECK_SIGNLE(sem);
        } copy];
        [self.requestInvokations addObject:block];
    }
    [self.associatedLoop explicitRequestHandle];
    MakeDispatchSemaphoreWaitWithTimeout(sem)
}

#pragma exec

- (int)beginExecuteWithCommand:(NSString*)withCommand
                   withTimeout:(NSNumber*)withTimeoutSecond
                  withOnCreate:(dispatch_block_t)withOnCreate
                    withOutput:(nullable void (^)(NSString*))withOutput
       withContinuationHandler:(nullable BOOL (^)(void))withContinuationBlock {
    if (self.destroyed) return 0;
    __block int exitCode = 0;
    NSRLog(@"requesting execute: %@", withCommand);
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    @synchronized (self.requestInvokations) {
        id block = [^{
            [self unsafeExecuteRemote:withCommand
                       withExecTimeout:withTimeoutSecond
                          withOnCreate:withOnCreate
                            withOutput:withOutput
               withContinuationHandler:withContinuationBlock
                       withSetExitCode:&exitCode
               withCompletionSemaphore:sem];
        } copy];
        [self.requestInvokations addObject:block];
    }
    [self.associatedLoop explicitRequestHandle];
    dispatch_semaphore_wait(sem, DISPATCH_TIME_FOREVER);
    return exitCode;
}

- (void)beginShellWithTerminalType:(nullable NSString*)withTerminalType
                      withOnCreate:(dispatch_block_t)withOnCreate
                  withTerminalSize:(nullable CGSize (^)(void))withRequestTerminalSize
               withWriteDataBuffer:(nullable NSString* (^)(void))withWriteDataBuffer
              withOutputDataBuffer:(void (^)(NSString * _Nonnull))withOutputDataBuffer
           withContinuationHandler:(BOOL (^)(void))withContinuationBlock;
{
    if (self.destroyed) return;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    @synchronized (self.requestInvokations) {
        id block = [^{
            [self unsafeOpenShellWithTerminal:withTerminalType
                              withTerminalSize:withRequestTerminalSize
                                 withWriteData:withWriteDataBuffer
                                    withOutput:withOutputDataBuffer
                                  withOnCreate:withOnCreate
                       withContinuationHandler:withContinuationBlock
                       withCompletionSemaphore:sem];
        } copy];
        [self.requestInvokations addObject:block];
    }
    [self.associatedLoop explicitRequestHandle];
    dispatch_semaphore_wait(sem, DISPATCH_TIME_FOREVER);
}

#pragma port

- (void)createPortForwardWithLocalPort:(NSNumber*)localPort
                 withForwardTargetHost:(NSString*)targetHost
                 withForwardTargetPort:(NSNumber*)targetPort
                          withOnCreate:(dispatch_block_t)withOnCreate
               withContinuationHandler:(BOOL (^)(void))continuationBlock
{
    if (self.destroyed) return;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    @synchronized (self.requestInvokations) {
        id block = [^{
            [self unsafeCreatePortForwardWithLocalPort:localPort
                                  withForwardTargetHost:targetHost
                                  withForwardTargetPort:targetPort
                                           withOnCreate:withOnCreate
                                withContinuationHandler:continuationBlock
                                withCompletionSemaphore:sem];
        } copy];
        [self.requestInvokations addObject:block];
    }
    [self.associatedLoop explicitRequestHandle];
    dispatch_semaphore_wait(sem, DISPATCH_TIME_FOREVER);
}

- (void)createPortForwardWithRemotePort:(NSNumber*)remotePort
                  withForwardTargetHost:(NSString*)targetHost
                  withForwardTargetPort:(NSNumber*)targetPort
                           withOnCreate:(dispatch_block_t)withOnCreate
                withContinuationHandler:(BOOL (^)(void))continuationBlock
{
    if (self.destroyed) return;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    @synchronized (self.requestInvokations) {
        id block = [^{
            [self unsafeCreatePortForwardWithRemotePort:remotePort
                                   withForwardTargetHost:targetHost
                                   withForwardTargetPort:targetPort
                                            withOnCreate:withOnCreate
                                 withContinuationHandler:continuationBlock
                                 withCompletionSemaphore:sem];
        } copy];
        [self.requestInvokations addObject:block];
    }
    [self.associatedLoop explicitRequestHandle];
    dispatch_semaphore_wait(sem, DISPATCH_TIME_FOREVER);
}

- (void)createDynamicPortForwardWithLocalPort:(NSNumber *)localPort
                                 withOnCreate:(dispatch_block_t)withOnCreate
                      withContinuationHandler:(BOOL (^)(void))continuationBlock
{
    if (self.destroyed) return;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    @synchronized (self.requestInvokations) {
        id block = [^{
            [self unsafeCreateDynamicPortForwardWithLocalPort:localPort
                                                 withOnCreate:withOnCreate
                                      withContinuationHandler:continuationBlock
                                      withCompletionSemaphore:sem];
        } copy];
        [self.requestInvokations addObject:block];
    }
    [self.associatedLoop explicitRequestHandle];
    dispatch_semaphore_wait(sem, DISPATCH_TIME_FOREVER);
}

#pragma sftp

- (void)requestConnectFileTransferAndWait {
    if (self.destroyed) return;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    @synchronized (self.requestInvokations) {
        id block = [^{
            if (!self.destroyed) {
                [self unsafeConnectFileTransferWithCompleteBlock:^{
                    DISPATCH_SEMAPHORE_CHECK_SIGNLE(sem);
                }];
            } else {
                DISPATCH_SEMAPHORE_CHECK_SIGNLE(sem);
            }
        } copy];
        [self.requestInvokations addObject:block];
    }
    [self.associatedLoop explicitRequestHandle];
    MakeDispatchSemaphoreWaitWithTimeout(sem);
}
- (BOOL)requestConnectPrivilegedFileTransferWithSudoPassword:(nullable NSString *)password {
    if (self.destroyed) return NO;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    __block BOOL success = NO;
    @synchronized (self.requestInvokations) {
        id block = [^{
            if (!self.destroyed) {
                success = [self unsafeConnectPrivilegedFileTransferWithSudoPassword:password];
            }
            DISPATCH_SEMAPHORE_CHECK_SIGNLE(sem);
        } copy];
        [self.requestInvokations addObject:block];
    }
    [self.associatedLoop explicitRequestHandle];
    MakeDispatchSemaphoreWaitWithTimeout(sem);
    return success;
}

- (void)requestDisconnectFileTransferAndWait {
    if (self.destroyed) return;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    @synchronized (self.requestInvokations) {
        id block = [^{
            [self unsafeFileTransferCloseFor:self.associatedFileTransfer];
            self.associatedFileTransfer = NULL;
            self.connectedFileTransfer = NO;
            self.privilegedFileTransfer = NO;
            DISPATCH_SEMAPHORE_CHECK_SIGNLE(sem);
        } copy];
        [self.requestInvokations addObject:block];
    }
    [self.associatedLoop explicitRequestHandle];
    MakeDispatchSemaphoreWaitWithTimeout(sem);
}

- (nullable NSArray<NSRemoteFile *>*)requestFileListAt:(NSString*)atDirPath {
    if (self.destroyed) return NULL;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    __block NSArray<NSRemoteFile*>* result = NULL;
    @synchronized (self.requestInvokations) {
        id block = [^{
            if (!self.destroyed) {
                result = [self unsafeGetDirFileListAt:atDirPath];
            }
            DISPATCH_SEMAPHORE_CHECK_SIGNLE(sem);
        } copy];
        [self.requestInvokations addObject:block];
    }
    [self.associatedLoop explicitRequestHandle];
    MakeDispatchSemaphoreWaitWithTimeout(sem);
    return result;
}
- (nullable NSRemoteFile*)requestFileInfoAt:(NSString*)atPath {
    if (self.destroyed) return NULL;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    __block NSRemoteFile *result = NULL;
    @synchronized (self.requestInvokations) {
        id block = [^{
            if (!self.destroyed) {
                result = [self unsafeGetFileInfo:atPath];
            }
            DISPATCH_SEMAPHORE_CHECK_SIGNLE(sem);
        } copy];
        [self.requestInvokations addObject:block];
    }
    [self.associatedLoop explicitRequestHandle];
    MakeDispatchSemaphoreWaitWithTimeout(sem);
    return result;
}

- (nullable NSString *)requestRealPathAt:(NSString *)atPath {
    if (self.destroyed) return NULL;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    __block NSString *result = NULL;
    @synchronized (self.requestInvokations) {
        id block = [^{
            if (!self.destroyed) {
                result = [self unsafeRealPathAt:atPath];
            }
            DISPATCH_SEMAPHORE_CHECK_SIGNLE(sem);
        } copy];
        [self.requestInvokations addObject:block];
    }
    [self.associatedLoop explicitRequestHandle];
    MakeDispatchSemaphoreWaitWithTimeout(sem);
    return result;
}

- (BOOL)requestSetPermissionsAndWait:(unsigned long)mode atPath:(NSString *)atPath {
    if (self.destroyed) return NO;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    __block BOOL success = NO;
    @synchronized (self.requestInvokations) {
        id block = [^{
            if (!self.destroyed) {
                success = [self unsafeSetPermissions:mode atPath:atPath];
            }
            DISPATCH_SEMAPHORE_CHECK_SIGNLE(sem);
        } copy];
        [self.requestInvokations addObject:block];
    }
    [self.associatedLoop explicitRequestHandle];
    MakeDispatchSemaphoreWaitWithTimeout(sem);
    return success;
}

- (BOOL) requestRenameFileAndWait:(NSString *)atPath
                      withNewPath:(NSString *)newPath
{
    if (self.destroyed) return NO;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    __block BOOL success = NO;
    @synchronized (self.requestInvokations) {
        id block = [^{
            if (!self.destroyed) {
                success = [self unsafeRenameFileAndWait:atPath
                                             withNewPath:newPath];
            }
            DISPATCH_SEMAPHORE_CHECK_SIGNLE(sem);
        } copy];
        [self.requestInvokations addObject:block];
    }
    [self.associatedLoop explicitRequestHandle];
    MakeDispatchSemaphoreWaitWithTimeout(sem);
    return success;
}

- (BOOL)requestUploadForFileAndWait:(NSString*)atPath
                        toDirectory:(NSString*)toDirectory
                         onProgress:(NSRemoteFileTransferProgressBlock _Nonnull)onProgress
            withContinuationHandler:(BOOL (^)(void))continuationBlock
{
    return [self requestUploadForFileAndWait:atPath
                                 toDirectory:toDirectory
                                       named:nil
                                  onProgress:onProgress
                     withContinuationHandler:continuationBlock];
}

- (BOOL)requestUploadForFileAndWait:(NSString*)atPath
                        toDirectory:(NSString*)toDirectory
                              named:(nullable NSString*)name
                         onProgress:(NSRemoteFileTransferProgressBlock _Nonnull)onProgress
            withContinuationHandler:(BOOL (^)(void))continuationBlock
{
    if (self.destroyed) return NO;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    __block BOOL success = NO;
    @synchronized (self.requestInvokations) {
        id block = [^{
            if (!self.destroyed) {
                success = [self unsafeUploadRecursiveForFile:atPath
                                                  toDirectory:toDirectory
                                                        named:name
                                                   onProgress:onProgress
                                      withContinuationHandler:continuationBlock
                                                        depth:0];
            }
            DISPATCH_SEMAPHORE_CHECK_SIGNLE(sem);
        } copy];
        [self.requestInvokations addObject:block];
    }
    [self.associatedLoop explicitRequestHandle];
    dispatch_semaphore_wait(sem, DISPATCH_TIME_FOREVER);
    return success;
}

- (BOOL)requestDeleteForFileAndWait:(NSString*)atPath
                  withProgressBlock:(NSRemoteFileDeleteProgressBlock _Nonnull)onProgress
            withContinuationHandler:(BOOL (^)(void))continuationBlock
{
    if (self.destroyed) return NO;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    __block BOOL success = NO;
    @synchronized (self.requestInvokations) {
        id block = [^{
            if (!self.destroyed) {
                success = [self unsafeDeleteForFile:atPath
                                   withProgressBlock:onProgress
                             withContinuationHandler:continuationBlock];
            }
            DISPATCH_SEMAPHORE_CHECK_SIGNLE(sem);
        } copy];
        [self.requestInvokations addObject:block];
    }
    [self.associatedLoop explicitRequestHandle];
    dispatch_semaphore_wait(sem, DISPATCH_TIME_FOREVER);
    return success;
}

- (BOOL)requestCreateDirAndWait:(NSString*)atPath
{
    if (self.destroyed) return NO;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    __block BOOL success = NO;
    @synchronized (self.requestInvokations) {
        id block = [^{
            if (!self.destroyed) {
                success = [self unsafeCreateDirAndWait:atPath];
            }
            DISPATCH_SEMAPHORE_CHECK_SIGNLE(sem);
        } copy];
        [self.requestInvokations addObject:block];
    }
    [self.associatedLoop explicitRequestHandle];
    MakeDispatchSemaphoreWaitWithTimeout(sem);
    return success;
}

- (BOOL)requestDownloadFromFileAndWait:(NSString*)atPath
                           toLocalPath:(NSString*)toPath
                            onProgress:(NSRemoteFileTransferProgressBlock)onProgress
               withContinuationHandler:(BOOL (^)(void))continuationBlock
{
    if (self.destroyed) return NO;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    __block BOOL success = NO;
    @synchronized (self.requestInvokations) {
        id block = [^{
            if (!self.destroyed) {
                success = [self unsafeDownloadRecursiveAtPath:atPath
                                                   toLocalPath:toPath
                                                    onProgress:onProgress
                                       withContinuationHandler:continuationBlock
                                                         depth:0];
            }
            DISPATCH_SEMAPHORE_CHECK_SIGNLE(sem);
        } copy];
        [self.requestInvokations addObject:block];
    }
    [self.associatedLoop explicitRequestHandle];
    dispatch_semaphore_wait(sem, DISPATCH_TIME_FOREVER);
    return success;
}

- (BOOL)requestDownloadRangeFromFileAndWait:(NSString*)atPath
                                toLocalPath:(NSString*)toPath
                                     offset:(unsigned long long)offset
                                     length:(unsigned long long)length
                                 onProgress:(nullable void (^)(long long chunkBytesCompleted))onProgress
                    withContinuationHandler:(nullable BOOL (^)(void))continuationBlock
{
    if (self.destroyed) return NO;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    __block BOOL success = NO;
    @synchronized (self.requestInvokations) {
        id block = [^{
            if (!self.destroyed) {
                success = [self unsafeDownloadRangeFromFile:atPath
                                                toLocalPath:toPath
                                                     offset:offset
                                                     length:length
                                                 onProgress:onProgress
                                    withContinuationHandler:continuationBlock];
            }
            DISPATCH_SEMAPHORE_CHECK_SIGNLE(sem);
        } copy];
        [self.requestInvokations addObject:block];
    }
    [self.associatedLoop explicitRequestHandle];
    dispatch_semaphore_wait(sem, DISPATCH_TIME_FOREVER);
    return success;
}

- (BOOL)requestDownloadChunksFromFileAndWait:(NSString *)atPath
                                 toLocalPath:(NSString *)toPath
                                   nextChunk:(BOOL (^)(unsigned long long *outOffset,
                                                       unsigned long long *outLength,
                                                       NSInteger *outIndex))nextChunk
                             onChunkProgress:(nullable void (^)(NSInteger chunkIndex, long long chunkBytesCompleted))onChunkProgress
                             onChunkComplete:(nullable void (^)(NSInteger chunkIndex))onChunkComplete
                                 onChunkFail:(nullable BOOL (^)(NSInteger chunkIndex, NSString * _Nullable error))onChunkFail
                     withContinuationHandler:(nullable BOOL (^)(void))continuationBlock
{
    if (self.destroyed) return NO;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    __block BOOL success = NO;
    @synchronized (self.requestInvokations) {
        id block = [^{
            if (!self.destroyed) {
                success = [self unsafeDownloadChunksFromFile:atPath
                                                 toLocalPath:toPath
                                                   nextChunk:nextChunk
                                             onChunkProgress:onChunkProgress
                                             onChunkComplete:onChunkComplete
                                                 onChunkFail:onChunkFail
                                     withContinuationHandler:continuationBlock];
            }
            DISPATCH_SEMAPHORE_CHECK_SIGNLE(sem);
        } copy];
        [self.requestInvokations addObject:block];
    }
    [self.associatedLoop explicitRequestHandle];
    dispatch_semaphore_wait(sem, DISPATCH_TIME_FOREVER);
    return success;
}

// MARK: - HELPER

- (nullable NSString*)peekLastError {
    NSString *result;
    @synchronized (self) {
        result = self.lastError;
    }
    return [result isEqualToString:@""] ? NULL : result;
}

- (nullable NSString*)getLastError {
    NSString *result;
    @synchronized (self) {
        result = self.lastError;
        self.lastError = NULL;
    }
    if ([result isEqualToString:@""]) {
        return NULL;
    }
    return result;
}

- (nullable NSString*)getLastFileTransferError {
    NSString *result;
    @synchronized (self) {
        result = self.lastFileTransferError;
        self.lastFileTransferError = NULL;
    }
    if ([result isEqualToString:@""]) {
        return NULL;
    }
    return result;
}

// MARK: - UNCHECKED CONCURRENCY

#pragma control

/// Puts the host key algorithms the preference names ahead of libssh2's own
/// order. A server with several host keys presents the first kind the client
/// asks for, and libssh2's order has changed between versions: a key saved
/// under one order would otherwise look like a changed key under the next.
- (void)unsafePreferHostKeyAlgorithmsForSession:(LIBSSH2_SESSION *)session {
    NSRemoteShellHostKeyPreference preference = [NSRemoteShell hostKeyPreference];
    if (!preference) { return; }
    NSArray<NSString *> *preferred = preference(self.remoteHost, self.remotePort);
    if (preferred.count == 0) { return; }

    const char **supported = NULL;
    int count = libssh2_session_supported_algs(session, LIBSSH2_METHOD_HOSTKEY, &supported);
    if (count <= 0 || !supported) { return; }
    NSMutableArray<NSString *> *order = [[NSMutableArray alloc] initWithCapacity:count + preferred.count];
    NSMutableSet<NSString *> *listed = [[NSMutableSet alloc] init];
    for (NSString *name in preferred) {
        if (name.length == 0 || [listed containsObject:name]) { continue; }
        [listed addObject:name];
        [order addObject:name];
    }
    for (int index = 0; index < count; index++) {
        NSString *name = supported[index] ? [NSString stringWithUTF8String:supported[index]] : nil;
        if (name.length == 0 || [listed containsObject:name]) { continue; }
        [listed addObject:name];
        [order addObject:name];
    }
    libssh2_free(session, supported);

    // A name libssh2 does not know is dropped from the list by libssh2 itself.
    NSString *prefs = [order componentsJoinedByString:@","];
    int rc = libssh2_session_method_pref(session, LIBSSH2_METHOD_HOSTKEY, prefs.UTF8String);
    if (rc != 0) {
        NSRLog(@"host key preference %@ for %@ was not taken: %d", prefs, self.remoteHost, rc);
    }
}

- (void)unsafeConnect {
    [self unsafeDisconnect];
    @synchronized (self) {
        self.lastError = NULL;
    }

    int sock = 0;
    int tunnelSock = 0;
    @synchronized (self) {
        tunnelSock = self.preconnectedTunnelSocket;
        self.preconnectedTunnelSocket = 0;
    }
    if (tunnelSock > 0) {
        sock = tunnelSock;
    } else if (self.proxyCommand.length > 0) {
        NSString *failure = nil;
        sock = [GenericNetworking createSocketWithProxyCommand:self.proxyCommand
                                                     targetHost:self.remoteHost
                                                     targetPort:self.remotePort
                                                        failure:&failure];
        if (!sock) {
            NSRLog(@"proxy command failed for %@: %@", self.remoteHost, failure);
            @synchronized (self) {
                self.lastError = failure ?: @"The proxy command did not start.";
            }
            return;
        }
    } else {
        NSString *socketFailure = nil;
        sock = [GenericNetworking createSocketWithTargetHost:self.remoteHost
                                               withTargetPort:self.remotePort
                                         requireNonblockingIO:NO
                                           withConnectTimeout:self.operationTimeout
                                                      failure:&socketFailure];
        if (!sock) {
            NSRLog(@"failed to create socket to host: %@", socketFailure);
            if (socketFailure.length > 0) {
                @synchronized (self) {
                    self.lastError = socketFailure;
                }
            }
            return;
        }
    }
    [self.socketLock lock];
    self.associatedSocket = sock;
    [self.socketLock unlock];

    self.resolvedRemoteIpAddress = [GenericNetworking getResolvedIpAddressWith:sock];

    LIBSSH2_SESSION *constructorSession = libssh2_session_init_ex(0, 0, 0, (__bridge void*)(self));
    if (!constructorSession) {
        [self unsafeDisconnect];
        return;
    }
    self.associatedSession = constructorSession;

    libssh2_session_set_timeout(constructorSession, [self.operationTimeout doubleValue] * 1000);

    libssh2_session_set_blocking(constructorSession, 0);
    [self unsafePreferHostKeyAlgorithmsForSession:constructorSession];
    BOOL sessionHandshakeComplete = NO;
    BOOL handshakeTimedOut = NO;
    NSDate *date = [[NSDate alloc] initWithTimeIntervalSinceNow:MAX([self.operationTimeout doubleValue], 1.0)];
    while (!self.destroyed) {
        if ([date timeIntervalSinceNow] < 0) {
            handshakeTimedOut = YES;
            libssh2_session_set_last_error(self.associatedSession, LIBSSH2_ERROR_TIMEOUT, NULL);
            break;
        }
        long rc = libssh2_session_handshake(constructorSession, sock);
        if (rc == LIBSSH2_ERROR_EAGAIN) {
            NSRWaitForSessionSocket(constructorSession, sock, date, 50);
            continue;
        }
        sessionHandshakeComplete = (rc == 0);
        break;
    }
    if (!sessionHandshakeComplete) {
        NSString *proxyFailure = self.proxyCommand.length > 0
            ? [GenericNetworking proxyFailureForSocket:sock]
            : nil;
        // Read libssh2's error BEFORE unsafeDisconnect frees associatedSession
        // (unsafeDisconnect previously cleared associatedSession before reading it).
        NSString *handshakeFailure = proxyFailure;
        if (handshakeFailure.length == 0) {
            if (handshakeTimedOut) {
                handshakeFailure = [NSString stringWithFormat:@"SSH handshake with %@:%@ timed out.", self.remoteHost, self.remotePort];
            } else {
                [self unsafeReadLastError];
                @synchronized (self) {
                    handshakeFailure = self.lastError;
                }
            }
        }
        [self unsafeDisconnect];
        if (handshakeFailure.length > 0) {
            @synchronized (self) {
                self.lastError = handshakeFailure;
            }
        }
        return;
    }
    
    do {
        const char *banner = libssh2_session_banner_get(constructorSession);
        if (banner) {
            NSString *generateBanner = [[NSString alloc] initWithUTF8String:banner];
            self.remoteBanner = generateBanner;
        }
    } while (0);
    
    do {
        const char *hash = libssh2_hostkey_hash(constructorSession, LIBSSH2_HOSTKEY_HASH_SHA1);
        if (hash) {
            NSMutableString *fingerprint = [[NSMutableString alloc]
                                            initWithFormat:@"%02X", (unsigned char)hash[0]];
            for (int i = 1; i < 20; i++) {
                [fingerprint appendFormat:@":%02X", (unsigned char)hash[i]];
            }
            self.remoteFingerPrint = [fingerprint copy];
        }
    } while (0);
    
    // The handshake proved the server holds this key; whether it is the key
    // of the host we meant to reach is for the verifier to say.
    NSRemoteShellHostKeyVerifier verifier = [NSRemoteShell hostKeyVerifier];
    if (verifier) {
        size_t keyLength = 0;
        int keyType = LIBSSH2_HOSTKEY_TYPE_UNKNOWN;
        const char *key = libssh2_session_hostkey(constructorSession, &keyLength, &keyType);
        BOOL trusted = NO;
        if (key && keyLength > 0) {
            trusted = verifier(self.remoteHost,
                               self.remotePort,
                               NSRemoteShellHostKeyTypeName(keyType),
                               [NSData dataWithBytes:key length:keyLength]);
        }
        if (!trusted) {
            NSRLog(@"host key of %@ was not accepted, closing", self.remoteHost);
            [self unsafeDisconnect];
            @synchronized (self) {
                self.lastError = @"The server's host key was not accepted.";
            }
            return;
        }
    }
    
    // Keepalive every 10s (want_reply=0 so libssh2 never leaks unread
    // SSH_MSG_REQUEST_FAILURE replies); kernel SO_KEEPALIVE handles dead-peer
    // detection cleanly at the TCP layer.
    libssh2_keepalive_config(constructorSession, 0, 10);
    
    self.connected = YES;
    NSRLog(@"constructed libssh2 session to %@ with %@", self.remoteHost, self.resolvedRemoteIpAddress);
}

- (void)unsafeDisconnect {
    [self cancelAssociatedSocketSource];
    for (id<NSRemoteOperableObject> object in [self.operableObjects copy]) {
        if (object) { [object unsafeDisconnectAndPrepareForRelease]; }
    }
    self.operableObjects = [[NSMutableArray alloc] init];
    [self updateActivityAssertionActive:NO];
    
    // Read any pending libssh2 error before tearing down the session.
    [self unsafeReadLastError];
    
    [self unsafeFileTransferCloseFor:self.associatedFileTransfer];
    self.associatedFileTransfer = NULL;
    self.connectedFileTransfer = NO;
    self.privilegedFileTransfer = NO;
    
    [self unsafeSessionCloseFor:self.associatedSession];
    self.associatedSession = NULL;
    self.connected = NO;
    self.authenticated = NO;
    
    [self.socketLock lock];
    int sockToClose = self.associatedSocket;
    self.associatedSocket = 0;
    [self.socketLock unlock];
    if (sockToClose > 0) {
        [GenericNetworking destroyNativeSocket:sockToClose];
    }

    NSRemoteShell *parentToClose = nil;
    @synchronized (self) {
        if (self.preconnectedTunnelSocket > 0) {
            close(self.preconnectedTunnelSocket);
            self.preconnectedTunnelSocket = 0;
        }
        parentToClose = self.ownedParentShell;
        self.ownedParentShell = nil;
    }
    if (parentToClose) {
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            [parentToClose requestDisconnectAndWait];
            [parentToClose destroyPermanently];
        });
    }
    
    self.resolvedRemoteIpAddress = NULL;
    self.remoteBanner = NULL;
    self.remoteFingerPrint = NULL;
    
    self.keepAliveAttampt = 0;
    self.keepAliveLastAttampt = NULL;
    self.keepAliveLastSuccessAttampt = NULL;
}

- (void)unsafeDispatchSourceMakeDecision {
    if ([self.operableObjects count] > 0 && self.associatedSocket > 0) {
        [self updateActivityAssertionActive:YES];
        BOOL needsCreate = NO;
        [self.socketSourceLock lock];
        needsCreate = (self.associatedSocketSource == nil);
        [self.socketSourceLock unlock];
        if (needsCreate) {
            dispatch_source_t socketDataSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ,
                                                                        (uintptr_t)self.associatedSocket,
                                                                        0,
                                                                        dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0));
            if (!socketDataSource) {
                NSRLog(@"failed to create dispatch source for socket");
                [self unsafeDisconnect];
                return;
            }
            // Suspend the level-triggered read source on fire and resume it at
            // the end of handleRequestsIfNeeded so GCD does not spin while
            // TSEventLoop drains libssh2.
            __weak typeof(self) weakSelf = self;
            dispatch_source_set_event_handler(socketDataSource, ^{
                NSRemoteShell *strongSelf = weakSelf;
                if (!strongSelf) { return; }
                [strongSelf suspendAssociatedSocketSourceIfNeeded];
                [strongSelf.associatedLoop explicitRequestHandle];
            });
            [self.socketSourceLock lock];
            self.associatedSocketSource = socketDataSource;
            self.socketSourceSuspended = NO;
            [self.socketSourceLock unlock];
            dispatch_resume(socketDataSource);
        }
    } else {
        [self cancelAssociatedSocketSource];
        [self updateActivityAssertionActive:NO];
    }
}

- (void)unsafeKeepAliveCheck {
    // some ssh impl wont accept keep alive if not and may break connection
    if (!(self.isConnected && self.isAuthenticated)) {
        return;
    }
    
    // Check kernel socket state first: OS TCP keepalive or peer RST/FIN marks
    // the socket errored or closed even when libssh2_keepalive_send is idle.
    int sock = self.associatedSocket;
    if (sock > 0) {
        int soError = 0;
        socklen_t soLen = sizeof(soError);
        if (getsockopt(sock, SOL_SOCKET, SO_ERROR, &soError, &soLen) == 0 && soError != 0) {
            NSRLog(@"shell object at %p closing session due to socket error %d", self, soError);
            [self unsafeDisconnect];
            return;
        }
        if ([self.operableObjects count] == 0) {
            char peekByte = 0;
            ssize_t peek = recv(sock, &peekByte, 1, MSG_PEEK | MSG_DONTWAIT);
            if (peek == 0 || (peek < 0 && errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR)) {
                NSRLog(@"shell object at %p closing idle session after peer disconnect (peek=%zd errno=%d)", self, peek, errno);
                [self unsafeDisconnect];
                return;
            }
        }
    }
    
    // the session is valid, at most one attempt per interval
    // failed attempts used to retry on every event loop tick so a brief
    // congestion burst racked up max retries in well under a second
    if (self.keepAliveLastAttampt) {
        NSDate *nextRun = [self.keepAliveLastAttampt dateByAddingTimeInterval:KEEPALIVE_INTERVAL];
        if ([nextRun timeIntervalSinceNow] >= 0) {
            return;
        }
    }
    
    // now sending the keep alive packet
    self.keepAliveAttampt += 1;
    self.keepAliveLastAttampt = [[NSDate alloc] init];
    int nextInterval = 0;
    int retVal = libssh2_keepalive_send(self.associatedSession, &nextInterval);
    
    //Returns 0 on success, or LIBSSH2_ERROR_SOCKET_SEND on I/O errors.
    if (retVal == 0) {
        self.keepAliveLastSuccessAttampt = [[NSDate alloc] init];
        self.keepAliveAttampt = 0;
    } else {
        // treat anything else as error and close if retry too much times
        if (self.keepAliveAttampt > KEEPALIVE_ERROR_TOLERANCE_MAX_RETRY) {
            NSRLog(@"shell object at %p closing session due to broken pipe", self);
            [self unsafeDisconnect];
            return;
        }
        return;
    }
}

- (void)unsafeReadLastError {
    if (!self.associatedSession) { return; }
    long long rv = libssh2_session_last_errno(self.associatedSession);
    if (rv == 0 || rv == LIBSSH2_ERROR_EAGAIN) {
        return; // reset when get
    }
    char *msg;
    int len;
    libssh2_session_last_error(self.associatedSession, &msg, &len, 0);
    // clear error since we have it
    libssh2_session_set_last_error(self.associatedSession, 0, NULL);
    NSString *message = [[NSString alloc] initWithUTF8String:msg];
    NSRLog(@"shell object at %p setting last error %@", self, message);
    @synchronized (self) {
        self.lastError = message;
    }
}

/// Records libssh2's error when it gave one, `fallback` otherwise: a request
/// that timed out leaves an error with no message, which would tell the user
/// nothing.
- (void)unsafeSetLastErrorWithDefault:(NSString*)fallback {
    @synchronized (self) {
        self.lastError = NULL;
    }
    [self unsafeReadLastError];
    @synchronized (self) {
        if (self.lastError.length == 0) { self.lastError = fallback; }
    }
}

- (void)unsafeFileTransferCloseFor:(LIBSSH2_SFTP*)sftp {
    if (!sftp) return;
    NSDate *date = [[NSDate alloc] initWithTimeIntervalSinceNow:[self.operationTimeout intValue]];
    while (libssh2_sftp_shutdown(sftp) == LIBSSH2_ERROR_EAGAIN) {
        if ([date timeIntervalSinceNow] < 0) { break; }
        NSRWaitForSessionSocket(self.associatedSession, self.associatedSocket, date, 50);
    }
}

- (void)unsafeSessionCloseFor:(LIBSSH2_SESSION*)session {
    if (!session) return;
    NSDate *date = [[NSDate alloc] initWithTimeIntervalSinceNow:[self.operationTimeout intValue]];
    while (libssh2_session_disconnect(session, "closed by client") == LIBSSH2_ERROR_EAGAIN) {
        if ([date timeIntervalSinceNow] < 0) { break; }
        NSRWaitForSessionSocket(session, self.associatedSocket, date, 50);
    }
    // Nothing more is wanted from the server. Freeing closes each channel
    // still open, and closing waits for the server's reply; on a link that
    // went quiet (the Mac slept, the network changed) that reply never comes,
    // the loop below gives up, and the whole session, about 96 KB, leaks on
    // every reconnect. With the socket shut, libssh2 sees the link closed and
    // frees everything at once. The disconnect message, if it went out, is
    // still delivered before the FIN.
    if (self.associatedSocket > 0) {
        shutdown(self.associatedSocket, SHUT_RDWR);
    }
    while (libssh2_session_free(session) == LIBSSH2_ERROR_EAGAIN) {
        if ([date timeIntervalSinceNow] < 0) { break; }
        usleep(LIBSSH2_CONTINUE_EAGAIN_WAIT);
    }
}

- (BOOL)unsafeValidateSession {
    do {
        if (!self.associatedSocket) { break; }
        if (!self.associatedSession) { break; }
        if (!self.connected) { break; }
        return YES;
    } while (0);
    [self unsafeDisconnect];
    return NO;
}

- (BOOL)unsafeValidateSessionSFTP {
    do {
        if (!self.associatedSocket) { break; }
        if (!self.associatedSession) { break; }
        if (!self.connected) { break; }
        if (!self.isAuthenticated) { break; }
        if (!self.associatedFileTransfer) { break; }
        return YES;
    } while (0);
    [self unsafeDisconnect];
    return NO;
}

#pragma auth

typedef struct {
    const char *password;
    BOOL sent;
} NSRKbdIntPasswordContext;

static void NSRKbdIntPasswordCallback(const char *name,
                                      int name_len,
                                      const char *instruction,
                                      int instruction_len,
                                      int num_prompts,
                                      const LIBSSH2_USERAUTH_KBDINT_PROMPT *prompts,
                                      LIBSSH2_USERAUTH_KBDINT_RESPONSE *responses,
                                      void **abstract)
{
    (void)name;
    (void)name_len;
    (void)instruction;
    (void)instruction_len;
    if (!abstract || !*abstract || !prompts || !responses || num_prompts <= 0) {
        return;
    }
    NSRKbdIntPasswordContext *ctx = (NSRKbdIntPasswordContext *)(*abstract);
    if (!ctx->password || ctx->sent) {
        return;
    }
    for (int i = 0; i < num_prompts; i++) {
        BOOL isPasswordPrompt = (prompts[i].echo == 0);
        if (!isPasswordPrompt && prompts[i].text && prompts[i].length > 0) {
            NSString *promptText = [[NSString alloc] initWithBytes:prompts[i].text
                                                            length:prompts[i].length
                                                          encoding:NSUTF8StringEncoding];
            if (promptText && (
                [promptText rangeOfString:@"password" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                [promptText rangeOfString:@"passphrase" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                [promptText rangeOfString:@"密码"].location != NSNotFound ||
                [promptText rangeOfString:@"口令"].location != NSNotFound
            )) {
                isPasswordPrompt = YES;
            }
        }
        if (isPasswordPrompt) {
            char *copy = strdup(ctx->password);
            if (copy) {
                responses[i].text = copy;
                responses[i].length = (unsigned int)strlen(copy);
                ctx->sent = YES;
            }
            break;
        }
    }
}

- (BOOL)unsafeAuthListContains:(NSString *)method forUsername:(const char *)name deadline:(NSDate *)date outMethods:(NSString **)outMethods {
    LIBSSH2_SESSION *session = self.associatedSession;
    unsigned int nameLen = name ? (unsigned int)strlen(name) : 0;
    while (true) {
        if ([date timeIntervalSinceNow] < 0) {
            libssh2_session_set_last_error(session, LIBSSH2_ERROR_TIMEOUT, NULL);
            return NO;
        }
        char *list = libssh2_userauth_list(session, name ?: "", nameLen);
        if (list == NULL && libssh2_session_last_errno(session) == LIBSSH2_ERROR_EAGAIN) {
            NSRWaitForSessionSocket(session, self.associatedSocket, date, 50);
            continue;
        }
        if (list != NULL) {
            NSString *methods = [[NSString alloc] initWithUTF8String:list];
            if (outMethods) { *outMethods = methods; }
            NSArray<NSString *> *parts = [methods componentsSeparatedByString:@","];
            return [parts containsObject:method];
        }
        return NO;
    }
}

- (void)unsafeAuthenticateWith:(NSString*)username
                   andPassword:(NSString*)password {
    if (![self unsafeValidateSession]) {
        [self unsafeDisconnect];
        return;
    }
    if (self.authenticated) {
        return;
    }
    LIBSSH2_SESSION *session = self.associatedSession;
    const char *name = username ? [username UTF8String] : "";
    const char *pwd = password ? [password UTF8String] : "";
    BOOL authenticated = NO;
    long long lastRC = 0;

    // Enterprise servers (e.g. EulerOS / OpenSSH + PAM) often take longer than
    // 8s on reverse DNS or PAM delays during auth, and reusing a single deadline
    // across password + keyboard-interactive caused immediate -9 timeouts.
    NSTimeInterval prevTimeoutSec = MAX([self.operationTimeout doubleValue], 1.0);
    NSTimeInterval authTimeoutSec = MAX(prevTimeoutSec, 15.0);
    libssh2_session_set_timeout(session, (long)(authTimeoutSec * 1000.0));

    NSString *methods = nil;
    NSDate *listDeadline = [[NSDate alloc] initWithTimeIntervalSinceNow:authTimeoutSec];
    BOOL listHasPassword = [self unsafeAuthListContains:@"password"
                                            forUsername:name
                                               deadline:listDeadline
                                             outMethods:&methods];
    if (libssh2_userauth_authenticated(session) != 0) {
        authenticated = YES;
    }

    NSString *firstError = nil;
    BOOL listHasKbdInt = NO;
    if (methods.length > 0) {
        NSArray<NSString *> *parts = [methods componentsSeparatedByString:@","];
        listHasKbdInt = [parts containsObject:@"keyboard-interactive"];
    }

    // Try direct password when advertised or when the server returned no method list.
    BOOL shouldTryPassword = !authenticated && (methods.length == 0 || listHasPassword);
    if (shouldTryPassword) {
        NSDate *pwdDeadline = [[NSDate alloc] initWithTimeIntervalSinceNow:authTimeoutSec];
        while (true) {
            if ([pwdDeadline timeIntervalSinceNow] < 0) {
                libssh2_session_set_last_error(session, LIBSSH2_ERROR_TIMEOUT, NULL);
                lastRC = LIBSSH2_ERROR_TIMEOUT;
                break;
            }
            long long rc = libssh2_userauth_password_ex(session,
                                                        name, (unsigned int)strlen(name),
                                                        pwd, (unsigned int)strlen(pwd),
                                                        NULL);
            if (rc == LIBSSH2_ERROR_EAGAIN) {
                NSRWaitForSessionSocket(session, self.associatedSocket, pwdDeadline, 50);
                continue;
            }
            lastRC = rc;
            authenticated = (rc == 0);
            break;
        }
        [self unsafeReadLastError];
        @synchronized (self) { firstError = self.lastError; }
    }

    BOOL isFatalTransportError = (lastRC == LIBSSH2_ERROR_SOCKET_DISCONNECT
                                  || lastRC == LIBSSH2_ERROR_SOCKET_SEND
                                  || lastRC == LIBSSH2_ERROR_SOCKET_RECV);

    // Some servers (e.g. OpenSSH with PAM / ChallengeResponseAuthentication)
    // reject or omit direct "password" auth and expect "keyboard-interactive".
    // Give it a fresh deadline so a slow password attempt never starves it.
    BOOL shouldTryKbdInt = !authenticated && !isFatalTransportError && (listHasKbdInt || methods.length == 0);
    if (shouldTryKbdInt) {
        NSDate *kbdDeadline = [[NSDate alloc] initWithTimeIntervalSinceNow:authTimeoutSec];
        NSRKbdIntPasswordContext ctx = { .password = pwd, .sent = NO };
        void **slot = libssh2_session_abstract(session);
        void *previousAbstract = slot ? *slot : NULL;
        if (slot) { *slot = &ctx; }
        while (true) {
            if ([kbdDeadline timeIntervalSinceNow] < 0) {
                libssh2_session_set_last_error(session, LIBSSH2_ERROR_TIMEOUT, NULL);
                lastRC = LIBSSH2_ERROR_TIMEOUT;
                break;
            }
            int krc = libssh2_userauth_keyboard_interactive_ex(session,
                                                               name,
                                                               (unsigned int)strlen(name),
                                                               NSRKbdIntPasswordCallback);
            if (krc == LIBSSH2_ERROR_EAGAIN) {
                NSRWaitForSessionSocket(session, self.associatedSocket, kbdDeadline, 50);
                continue;
            }
            lastRC = krc;
            authenticated = (krc == 0);
            break;
        }
        if (slot) { *slot = previousAbstract; }
        [self unsafeReadLastError];
    } else if (!authenticated && methods.length > 0 && !listHasPassword && !listHasKbdInt) {
        @synchronized (self) {
            NSString *accepted = [methods stringByReplacingOccurrencesOfString:@"," withString:@", "];
            self.lastError = [NSString stringWithFormat:@"Authentication failed (server accepts: %@).", accepted];
        }
    }

    libssh2_session_set_timeout(session, (long)(prevTimeoutSec * 1000.0));

    if (authenticated) {
        @synchronized (self) { self.lastError = NULL; }
        self.authenticated = YES;
        NSRLog(@"authenticate success");
    } else {
        @synchronized (self) {
            if (lastRC == LIBSSH2_ERROR_TIMEOUT || lastRC == LIBSSH2_ERROR_SOCKET_TIMEOUT) {
                self.lastError = @"Authentication timed out while waiting for the server to respond.";
            } else if (self.lastError.length == 0) {
                if (firstError.length > 0) {
                    self.lastError = firstError;
                } else {
                    self.lastError = [NSString stringWithFormat:@"SSH authentication error (%lld).", lastRC];
                }
            }
        }
    }
}

- (void)unsafeAuthenticateWith:(NSString*)username
                  andPublicKey:(NSString*)publicKey
                 andPrivateKey:(NSString*)privateKey
                   andPassword:(NSString*)password {
    if (![self unsafeValidateSession]) {
        [self unsafeDisconnect];
        return;
    }
    if (self.authenticated) {
        return;
    }
    LIBSSH2_SESSION *session = self.associatedSession;
    BOOL authenticated = NO;
    NSDate *date = [[NSDate alloc] initWithTimeIntervalSinceNow:[self.operationTimeout intValue]];
    while (true) {
        if ([date timeIntervalSinceNow] < 0) {
            libssh2_session_set_last_error(session, LIBSSH2_ERROR_TIMEOUT, NULL);
            break;
        }
        const char *name = username ? [username UTF8String] : NULL;
        unsigned int nl = username ? (unsigned int)strlen(name) : 0;
        const char *pub = publicKey ? [publicKey UTF8String] : NULL;
        unsigned int pul = publicKey ? (unsigned int)strlen(pub): 0;
        const char *pri = privateKey ? [privateKey UTF8String] : NULL;
        unsigned int prl = privateKey ? (unsigned int)strlen(pri) : 0;
        const char *pwd = password ? [password UTF8String] : NULL;
        long long rc = libssh2_userauth_publickey_frommemory(session,
                                                             name, (unsigned int)nl,
                                                             pub, (unsigned int)pul,
                                                             pri, (unsigned int)prl,
                                                             pwd);
        if (rc == LIBSSH2_ERROR_EAGAIN) {
            NSRWaitForSessionSocket(session, self.associatedSocket, date, 50);
            continue;
        }
        authenticated = (rc == 0);
        break;
    }
    [self unsafeReadLastError];
    if (authenticated) {
        self.authenticated = YES;
        NSRLog(@"authenticate success");
    }
}

/// The key blob in an OpenSSH public key line ("ssh-ed25519 AAAA… comment").
static NSData *NSRAgentKeyBlob(NSString *publicKey) {
    NSArray<NSString *> *parts = [[publicKey stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]
                                  componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (parts.count < 2) { return nil; }
    return [[NSData alloc] initWithBase64EncodedString:parts[1] options:0];
}

- (void)unsafeAuthenticateWith:(NSString*)username withAgentSocket:(NSString*)socketPath publicKey:(NSString*)publicKey {
    if (![self unsafeValidateSession]) {
        [self unsafeDisconnect];
        return;
    }
    if (self.authenticated) {
        return;
    }
    LIBSSH2_SESSION *session = self.associatedSession;
    // What went wrong is shown to the user as is. This package has no strings
    // of its own: NSLocalizedString reads the app's catalog in the main bundle.
    NSString *failure = nil;
    BOOL authenticated = NO;
    NSData *wanted = publicKey.length > 0 ? NSRAgentKeyBlob(publicKey) : nil;
    if (publicKey.length > 0 && !wanted) {
        @synchronized (self) { self.lastError = NSLocalizedString(@"The public key this identity names cannot be read.", nil); }
        return;
    }
    LIBSSH2_AGENT *agent = libssh2_agent_init(session);
    if (!agent) {
        @synchronized (self) { self.lastError = NSLocalizedString(@"Could not start talking to the SSH agent.", nil); }
        return;
    }
    if (socketPath.length > 0) {
        libssh2_agent_set_identity_path(agent, [socketPath fileSystemRepresentation]);
    }
    do {
        if (libssh2_agent_connect(agent) != 0) {
            failure = socketPath.length > 0
                ? [NSString stringWithFormat:NSLocalizedString(@"No SSH agent answers at %@. Is it running?", nil), socketPath]
                : NSLocalizedString(@"No SSH agent answers at SSH_AUTH_SOCK. Is one running?", nil);
            break;
        }
        if (libssh2_agent_list_identities(agent) != 0) {
            failure = NSLocalizedString(@"The SSH agent did not list its keys.", nil);
            break;
        }
        struct libssh2_agent_publickey *identity = NULL;
        struct libssh2_agent_publickey *previous = NULL;
        int listed = 0;
        int offered = 0;
        while (!authenticated) {
            int rc = libssh2_agent_get_identity(agent, &identity, previous);
            if (rc != 0) { break; } // 1: no more keys, below 0: an error
            previous = identity;
            listed += 1;
            if (wanted && (identity->blob_len != wanted.length
                           || memcmp(identity->blob, wanted.bytes, wanted.length) != 0)) {
                continue;
            }
            offered += 1;
            // The agent may wait for the user to approve the signature
            // (Touch ID in 1Password), and libssh2 asks again until it has it.
            NSDate *deadline = [[NSDate alloc] initWithTimeIntervalSinceNow:25];
            while (true) {
                if ([deadline timeIntervalSinceNow] < 0) {
                    failure = NSLocalizedString(@"The SSH agent did not sign in time. Was the request approved?", nil);
                    break;
                }
                long rc = libssh2_agent_userauth(agent, [username UTF8String], identity);
                if (rc == LIBSSH2_ERROR_EAGAIN) {
                    NSRWaitForSessionSocket(session, self.associatedSocket, deadline, 50);
                    continue;
                }
                authenticated = (rc == 0);
                break;
            }
            if (failure) { break; }
        }
        if (authenticated || failure) { break; }
        if (listed == 0) {
            failure = NSLocalizedString(@"The SSH agent holds no keys.", nil);
        } else if (wanted && offered == 0) {
            failure = NSLocalizedString(@"The SSH agent does not hold the key this identity names.", nil);
        } else {
            failure = [NSString stringWithFormat:wanted
                       ? NSLocalizedString(@"The server did not accept the key from the SSH agent as %@.", nil)
                       : NSLocalizedString(@"The server did not accept any key from the SSH agent as %@.", nil),
                       username];
        }
    } while (0);
    libssh2_agent_disconnect(agent);
    libssh2_agent_free(agent);
    // libssh2's own error for a refused key says less than the one above.
    libssh2_session_set_last_error(session, 0, NULL);
    if (authenticated) {
        self.authenticated = YES;
        NSRLog(@"authenticate success");
    } else if (failure) {
        @synchronized (self) { self.lastError = failure; }
    }
}

// libssh2 sends the "none" request to ask which methods the server takes; a
// server that takes "none" itself answers with success instead of a list.
- (void)unsafeAuthenticateWithoutCredentials:(NSString*)username {
    if (![self unsafeValidateSession]) {
        [self unsafeDisconnect];
        return;
    }
    if (self.authenticated) {
        return;
    }
    LIBSSH2_SESSION *session = self.associatedSession;
    BOOL authenticated = NO;
    NSString *methods = nil;
    const char *name = username ? [username UTF8String] : "";
    NSDate *date = [[NSDate alloc] initWithTimeIntervalSinceNow:[self.operationTimeout intValue]];
    while (true) {
        if ([date timeIntervalSinceNow] < 0) {
            libssh2_session_set_last_error(session, LIBSSH2_ERROR_TIMEOUT, NULL);
            break;
        }
        char *list = libssh2_userauth_list(session, name, (unsigned int)strlen(name));
        if (list == NULL && libssh2_session_last_errno(session) == LIBSSH2_ERROR_EAGAIN) {
            NSRWaitForSessionSocket(session, self.associatedSocket, date, 50);
            continue;
        }
        authenticated = libssh2_userauth_authenticated(session) != 0;
        if (list != NULL) {
            methods = [[NSString alloc] initWithUTF8String:list];
        }
        break;
    }
    [self unsafeReadLastError];
    if (authenticated) {
        self.authenticated = YES;
        NSRLog(@"authenticate success");
    } else if (methods.length > 0) {
        // The list is the refusal: the server wants one of these instead.
        @synchronized (self) {
            self.lastError = [NSString stringWithFormat:@"The server wants credentials for %@: %@.",
                              username ?: @"", [methods stringByReplacingOccurrencesOfString:@"," withString:@", "]];
        }
    }
}

#pragma exec

- (void)unsafeExecuteRemote:(NSString*)command
            withExecTimeout:(NSNumber*)timeoutSecond
               withOnCreate:(dispatch_block_t)withOnCreate
                 withOutput:(void (^)(NSString * _Nonnull))responseDataBlock
    withContinuationHandler:(BOOL (^)(void))continuationBlock
            withSetExitCode:(int*)exitCode
    withCompletionSemaphore:(dispatch_semaphore_t)completionSemaphore
{
    if (exitCode) { *exitCode = 0; }
    
    if (![self unsafeValidateSession]) {
        [self unsafeDisconnect];
        DISPATCH_SEMAPHORE_CHECK_SIGNLE(completionSemaphore);
        return;
    }
    if (!self.authenticated) {
        DISPATCH_SEMAPHORE_CHECK_SIGNLE(completionSemaphore);
        return;
    }
    LIBSSH2_SESSION *session = self.associatedSession;
    LIBSSH2_CHANNEL *channel = NULL;
    
    NSDate *date = [[NSDate alloc] initWithTimeIntervalSinceNow:[self.operationTimeout intValue]];
    while (true) {
        if ([date timeIntervalSinceNow] < 0) {
            libssh2_session_set_last_error(self.associatedSession, LIBSSH2_ERROR_TIMEOUT, NULL);
            break;
        }
        LIBSSH2_CHANNEL *channelBuilder = libssh2_channel_open_session(session);
        if (channelBuilder) {
            libssh2_session_set_last_error(session, 0, NULL);
            channel = channelBuilder;
            break;
        }
        long rc = libssh2_session_last_errno(session);
        if (rc == LIBSSH2_ERROR_EAGAIN) {
            NSRWaitForSessionSocket(session, self.associatedSocket, date, 50);
            continue;
        }
        break;
    }
    [self unsafeReadLastError];
    if (!channel) {
        NSRLog(@"failed to allocate channel");
        DISPATCH_SEMAPHORE_CHECK_SIGNLE(completionSemaphore);
        return;
    }
    NSRemoteChannel *channelObject = [[NSRemoteChannel alloc] initWithRepresentedSession:session
                                                                   withRepresentedChanel:channel];
    
    BOOL channelStartupCompleted = NO;
    date = [[NSDate alloc] initWithTimeIntervalSinceNow:[self.operationTimeout intValue]];
    while (true) {
        if ([date timeIntervalSinceNow] < 0) {
            libssh2_session_set_last_error(session, LIBSSH2_ERROR_TIMEOUT, NULL);
            break;
        }
        long rc = libssh2_channel_exec(channel, [command UTF8String]);
        if (rc == LIBSSH2_ERROR_EAGAIN) { NSRWaitForSessionSocket(session, self.associatedSocket, date, 50); continue; }
        channelStartupCompleted = (rc == 0);
        break;
    }
    if (!channelStartupCompleted) {
        [channelObject unsafeDisconnectAndPrepareForRelease];
        DISPATCH_SEMAPHORE_CHECK_SIGNLE(completionSemaphore);
        return;
    }
    
    if ([timeoutSecond doubleValue] > 0) {
        [channelObject setChannelTimeoutWith:[timeoutSecond doubleValue]];
    }
    
    if (responseDataBlock) { [channelObject setReceivedDataChain:responseDataBlock]; }
    if (continuationBlock) { [channelObject setContinuationChain:continuationBlock]; }
    
    if (completionSemaphore) {
        [channelObject onTermination:^{
            *exitCode = channelObject.exitStatus;
            DISPATCH_SEMAPHORE_CHECK_SIGNLE(completionSemaphore);
        }];
    }
    
    [self.operableObjects addObject:channelObject];
    if (withOnCreate) { withOnCreate(); }
}

- (void)unsafeOpenShellWithTerminal:(nullable NSString*)terminalType
                   withTerminalSize:(nullable CGSize (^)(void))requestTerminalSize
                      withWriteData:(nullable NSString* (^)(void))requestWriteData
                         withOutput:(void (^)(NSString * _Nonnull))responseDataBlock
                       withOnCreate:(dispatch_block_t)withOnCreate
            withContinuationHandler:(BOOL (^)(void))continuationBlock
            withCompletionSemaphore:(dispatch_semaphore_t)completionSemaphore {
    if (![self unsafeValidateSession]) {
        [self unsafeDisconnect];
        DISPATCH_SEMAPHORE_CHECK_SIGNLE(completionSemaphore);
        return;
    }
    if (!self.authenticated) {
        DISPATCH_SEMAPHORE_CHECK_SIGNLE(completionSemaphore);
        return;
    }
    LIBSSH2_SESSION *session = self.associatedSession;
    LIBSSH2_CHANNEL *channel = NULL;
    NSDate *date = [[NSDate alloc] initWithTimeIntervalSinceNow:[self.operationTimeout intValue]];
    while (true) {
        if ([date timeIntervalSinceNow] < 0) {
            libssh2_session_set_last_error(self.associatedSession, LIBSSH2_ERROR_TIMEOUT, NULL);
            break;
        }
        LIBSSH2_CHANNEL *channelBuilder = libssh2_channel_open_session(session);
        if (channelBuilder) {
            libssh2_session_set_last_error(session, 0, NULL);
            channel = channelBuilder;
            break;
        }
        long rc = libssh2_session_last_errno(session);
        if (rc == LIBSSH2_ERROR_EAGAIN) {
            NSRWaitForSessionSocket(session, self.associatedSocket, date, 50);
            continue;
        }
        break;
    }
    [self unsafeReadLastError];
    if (!channel) {
        NSRLog(@"failed to allocate channel");
        DISPATCH_SEMAPHORE_CHECK_SIGNLE(completionSemaphore);
        return;
    }
    NSRemoteChannel *channelObject = [[NSRemoteChannel alloc] initWithRepresentedSession:session
                                                                   withRepresentedChanel:channel];
    channelObject.textEncoding = self.textEncoding;
    if (requestTerminalSize) { [channelObject setTerminalSizeChain:requestTerminalSize]; }
    if (requestWriteData) { [channelObject setRequestDataChain:requestWriteData]; }
    if (responseDataBlock) { [channelObject setReceivedDataChain:responseDataBlock]; }
    if (self.rawOutputInterceptor) { [channelObject setRawOutputInterceptor:self.rawOutputInterceptor]; }
    if (continuationBlock) { [channelObject setContinuationChain:continuationBlock]; }
    
    do {
        NSString *requestPseudoTermial = @"xterm";
        if (terminalType) { requestPseudoTermial = terminalType; }
        BOOL requestedPty = NO;
        date = [[NSDate alloc] initWithTimeIntervalSinceNow:[self.operationTimeout intValue]];
        while (true) {
            if ([date timeIntervalSinceNow] < 0) {
                libssh2_session_set_last_error(session, LIBSSH2_ERROR_TIMEOUT, NULL);
                break;
            }
            long rc = libssh2_channel_request_pty(channel, [requestPseudoTermial UTF8String]);
            if (rc == LIBSSH2_ERROR_EAGAIN) {
                NSRWaitForSessionSocket(session, self.associatedSocket, date, 50);
                continue;
            }
            requestedPty = (rc == 0);
            break;
        }
        if (!requestedPty) {
            NSRLog(@"failed to request pty");
            [self unsafeSetLastErrorWithDefault:@"The server did not grant a terminal (pty) for this session."];
            [channelObject unsafeDisconnectAndPrepareForRelease];
            DISPATCH_SEMAPHORE_CHECK_SIGNLE(completionSemaphore);
            return;
        }
    } while (0);
    
    do {
        BOOL channelStartupCompleted = NO;
        date = [[NSDate alloc] initWithTimeIntervalSinceNow:[self.operationTimeout intValue]];
        while (true) {
            if ([date timeIntervalSinceNow] < 0) {
                libssh2_session_set_last_error(session, LIBSSH2_ERROR_TIMEOUT, NULL);
                break;
            }
            long rc = libssh2_channel_shell(channel);
            if (rc == LIBSSH2_ERROR_EAGAIN) { NSRWaitForSessionSocket(session, self.associatedSocket, date, 50); continue; }
            channelStartupCompleted = (rc == 0);
            break;
        }
        if (!channelStartupCompleted) {
            NSRLog(@"failed to start shell");
            [self unsafeSetLastErrorWithDefault:@"The server did not start a shell for this session."];
            [channelObject unsafeDisconnectAndPrepareForRelease];
            DISPATCH_SEMAPHORE_CHECK_SIGNLE(completionSemaphore);
            return;
        }
    } while (0);
    
    // The real size goes out only once the shell is up: some servers, such as
    // JumpServer's Koko bastion, never answer a shell request that follows a
    // window-change, so the session would time out before it starts.
    [channelObject unsafeChannelTerminalSizeUpdate];
    
    __weak typeof(self) weakSelf = self;
    [channelObject onTermination:^{
        weakSelf.activeShellChannel = nil;
        if (completionSemaphore) {
            DISPATCH_SEMAPHORE_CHECK_SIGNLE(completionSemaphore);
        }
    }];
    self.activeShellChannel = channelObject;
    
    [self.operableObjects addObject:channelObject];
    if (withOnCreate) { withOnCreate(); }
}

- (void)enqueueRawWriteData:(NSData * _Nonnull)data {
    NSRemoteChannel *channel = self.activeShellChannel;
    if (!channel || data.length == 0) { return; }
    [channel enqueueRawWriteData:data];
    [self.associatedLoop explicitRequestHandle];
}

#pragma forward

- (void)unsafeCreatePortForwardWithLocalPort:(NSNumber*)localPort
                       withForwardTargetHost:(NSString*)targetHost
                       withForwardTargetPort:(NSNumber*)targetPort
                                withOnCreate:(dispatch_block_t)withOnCreate
                     withContinuationHandler:(BOOL (^)(void))continuationBlock
                     withCompletionSemaphore:(dispatch_semaphore_t)completionSemaphore
{
    NSRLog(@"requested port forward from localhost:%@ --tunnel--> %@:%@", [localPort stringValue], targetHost, [targetPort stringValue]);
    BOOL invalid = NO ||
    ![GenericNetworking isValidateWithPort:localPort] ||
    ![GenericNetworking isValidateWithPort:targetPort] ||
    [targetHost isEqualToString:@""];
    if (invalid) {
        DISPATCH_SEMAPHORE_CHECK_SIGNLE(completionSemaphore);
        NSRLog(@"invalid parameter was found");
        return;
    }
    
    if (![self unsafeValidateSession]) {
        [self unsafeDisconnect];
        DISPATCH_SEMAPHORE_CHECK_SIGNLE(completionSemaphore);
        return;
    }
    if (!self.authenticated) {
        DISPATCH_SEMAPHORE_CHECK_SIGNLE(completionSemaphore);
        return;
    }
    
    int sock4 = [GenericNetworking createSocketNonblockingListenerWithLocalPort:localPort];
    if (sock4 <= 0) {
        DISPATCH_SEMAPHORE_CHECK_SIGNLE(completionSemaphore);
        return;
    }
    
    NSRLog(@"processing channel startup for direct tcpip");
    
    LIBSSH2_SESSION *session = self.associatedSession;
    NSLocalForward *operator = [[NSLocalForward alloc] initWithRepresentedSession:session
                                                            withRepresentedSocket:sock4
                                                                   withTargetHost:targetHost
                                                                   withTargetPort:targetPort
                                                                    withLocalPort:localPort
                                                                      withTimeout:self.operationTimeout
    ];
    
    [operator setContinuationChain:continuationBlock];
    __weak typeof(self) weakSelf = self;
    [operator setWakeHandler:^{
        [weakSelf.associatedLoop explicitRequestHandle];
    }];
    
    if (completionSemaphore) {
        [operator onTermination:^{
            DISPATCH_SEMAPHORE_CHECK_SIGNLE(completionSemaphore);
        }];
    }
    
    [self.operableObjects addObject:operator];
    if (withOnCreate) { withOnCreate(); }
}

- (void)unsafeCreatePortForwardWithRemotePort:(NSNumber*)remotePort
                        withForwardTargetHost:(NSString*)targetHost
                        withForwardTargetPort:(NSNumber*)targetPort
                                 withOnCreate:(dispatch_block_t)withOnCreate
                      withContinuationHandler:(BOOL (^)(void))continuationBlock
                      withCompletionSemaphore:(dispatch_semaphore_t)completionSemaphore
{
    NSRLog(@"requested port forward from remote:%@ --tunnel--> %@:%@", [remotePort stringValue], targetHost, [targetPort stringValue]);
    BOOL invalid = NO ||
    ![GenericNetworking isValidateWithPort:remotePort] ||
    ![GenericNetworking isValidateWithPort:targetPort] ||
    [targetHost isEqualToString:@""];
    if (invalid) {
        DISPATCH_SEMAPHORE_CHECK_SIGNLE(completionSemaphore);
        NSRLog(@"invalid parameter was found");
        return;
    }
    
    if (![self unsafeValidateSession]) {
        [self unsafeDisconnect];
        DISPATCH_SEMAPHORE_CHECK_SIGNLE(completionSemaphore);
        return;
    }
    if (!self.authenticated) {
        DISPATCH_SEMAPHORE_CHECK_SIGNLE(completionSemaphore);
        return;
    }
    
    LIBSSH2_SESSION *session = self.associatedSession;
    LIBSSH2_LISTENER *listener = NULL;
    NSDate *date = [[NSDate alloc] initWithTimeIntervalSinceNow:[self.operationTimeout intValue]];
    while (true) {
        if ([date timeIntervalSinceNow] < 0) {
            libssh2_session_set_last_error(self.associatedSession, LIBSSH2_ERROR_TIMEOUT, NULL);
            break;
        }
        LIBSSH2_LISTENER *builder = libssh2_channel_forward_listen_ex(session,
                                                                      "127.0.0.1", // for security reason
                                                                      [remotePort intValue],
                                                                      NULL,
                                                                      SOCKET_QUEUE_MAXSIZE);
        if (builder) {
            listener = builder;
            break;
        }
        long rc = libssh2_session_last_errno(session);
        // it's a bug
        // looks like libssh2 reading with dirty memory data
        if (rc == LIBSSH2_ERROR_EAGAIN) {
            NSRWaitForSessionSocket(session, self.associatedSocket, date, 50);
            continue;
        }
        break;
    }
    [self unsafeReadLastError];
    if (!listener) {
        DISPATCH_SEMAPHORE_CHECK_SIGNLE(completionSemaphore);
        NSRLog(@"libssh2_channel_forward_listen_ex was not able to receive listener");
        return;
    }
    
    NSRemoteForward *operator = [[NSRemoteForward alloc] initWithRepresentedSession:session
                                                            withRepresentedListener:listener
                                                                     withTargetHost:targetHost
                                                                     withTargetPort:targetPort
                                                                        withTimeout:self.operationTimeout];
    [operator setContinuationChain:continuationBlock];
    __weak typeof(self) weakSelf = self;
    [operator setWakeHandler:^{
        [weakSelf.associatedLoop explicitRequestHandle];
    }];
    
    if (completionSemaphore) {
        [operator onTermination:^{
            DISPATCH_SEMAPHORE_CHECK_SIGNLE(completionSemaphore);
        }];
    }
    
    [self.operableObjects addObject:operator];
    if (withOnCreate) { withOnCreate(); }
}

- (void)unsafeCreateDynamicPortForwardWithLocalPort:(NSNumber *)localPort
                                       withOnCreate:(dispatch_block_t)withOnCreate
                            withContinuationHandler:(BOOL (^)(void))continuationBlock
                            withCompletionSemaphore:(dispatch_semaphore_t)completionSemaphore
{
    NSRLog(@"requested dynamic SOCKS5 port forward on localhost:%@", [localPort stringValue]);
    if (![GenericNetworking isValidateWithPort:localPort]) {
        DISPATCH_SEMAPHORE_CHECK_SIGNLE(completionSemaphore);
        return;
    }
    if (![self unsafeValidateSession]) {
        [self unsafeDisconnect];
        DISPATCH_SEMAPHORE_CHECK_SIGNLE(completionSemaphore);
        return;
    }
    if (!self.authenticated) {
        DISPATCH_SEMAPHORE_CHECK_SIGNLE(completionSemaphore);
        return;
    }
    int sock4 = [GenericNetworking createSocketNonblockingListenerWithLocalPort:localPort];
    if (sock4 <= 0) {
        DISPATCH_SEMAPHORE_CHECK_SIGNLE(completionSemaphore);
        return;
    }

    LIBSSH2_SESSION *session = self.associatedSession;
    NSDynamicForward *operator = [[NSDynamicForward alloc] initWithRepresentedSession:session
                                                                withRepresentedSocket:sock4
                                                                        withLocalPort:localPort
                                                                          withTimeout:self.operationTimeout];
    [operator setContinuationChain:continuationBlock];
    __weak typeof(self) weakSelf = self;
    [operator setWakeHandler:^{
        [weakSelf.associatedLoop explicitRequestHandle];
    }];
    if (completionSemaphore) {
        [operator onTermination:^{
            DISPATCH_SEMAPHORE_CHECK_SIGNLE(completionSemaphore);
        }];
    }
    [self.operableObjects addObject:operator];
    if (withOnCreate) { withOnCreate(); }
}

- (int)unsafeOpenDirectTunnelSocketToHost:(NSString *)targetHost port:(NSNumber *)targetPort {
    if (![self unsafeValidateSession] || !self.authenticated || targetHost.length == 0 || ![GenericNetworking isValidateWithPort:targetPort]) {
        @synchronized (self) {
            self.lastError = @"Jump host session is not authenticated.";
        }
        return -1;
    }

    LIBSSH2_SESSION *session = self.associatedSession;
    NSDate *deadline = [[NSDate alloc] initWithTimeIntervalSinceNow:MAX([self.operationTimeout doubleValue], 8.0)];
    LIBSSH2_CHANNEL *channel = NULL;
    while (true) {
        if ([deadline timeIntervalSinceNow] < 0) {
            libssh2_session_set_last_error(session, LIBSSH2_ERROR_TIMEOUT, NULL);
            break;
        }
        LIBSSH2_CHANNEL *opened = libssh2_channel_direct_tcpip_ex(session,
                                                                  [targetHost UTF8String],
                                                                  [targetPort intValue],
                                                                  "127.0.0.1",
                                                                  0);
        if (opened) {
            channel = opened;
            break;
        }
        long rc = libssh2_session_last_errno(session);
        if (rc == LIBSSH2_ERROR_EAGAIN) {
            NSRWaitForSessionSocket(session, self.associatedSocket, deadline, 50);
            continue;
        }
        break;
    }
    [self unsafeReadLastError];
    if (!channel) {
        @synchronized (self) {
            if (self.lastError.length == 0) {
                self.lastError = [NSString stringWithFormat:@"Jump host could not open tunnel to %@:%@.", targetHost, targetPort];
            }
        }
        return -1;
    }

    int fds[2] = { -1, -1 };
    if (socketpair(AF_UNIX, SOCK_STREAM, 0, fds) != 0) {
        LIBSSH2_CHANNEL_SHUTDOWN(channel);
        return -1;
    }
    setsockopt(fds[0], SOL_SOCKET, SO_NOSIGPIPE, &(int){1}, sizeof(int));
    setsockopt(fds[1], SOL_SOCKET, SO_NOSIGPIPE, &(int){1}, sizeof(int));
    int flags = fcntl(fds[1], F_GETFL, 0);
    if (flags >= 0) {
        fcntl(fds[1], F_SETFL, flags | O_NONBLOCK);
    }

    NSRemoteChannelSocketPair *pair = [[NSRemoteChannelSocketPair alloc] initWithSocket:fds[1] withChannel:channel];
    __weak typeof(self) weakSelf = self;
    [pair setOnSocketReadable:^{
        [weakSelf.associatedLoop explicitRequestHandle];
    }];
    [self.operableObjects addObject:pair];
    [self unsafeDispatchSourceMakeDecision];
    return fds[0];
}

#pragma sftp

- (NSTimeInterval)transferStallTimeout {
    // Packet loss can stall TCP for 7–15 s during RTO backoff; decouple
    // mid-transfer stall detection from the short connect timeout.
    return MAX([self.operationTimeout doubleValue] * 4.0, 30.0);
}

- (BOOL)isFatalTransportError:(long)rc {
    switch (rc) {
        case LIBSSH2_ERROR_TIMEOUT:
        case LIBSSH2_ERROR_EAGAIN:
        case LIBSSH2_ERROR_SOCKET_NONE:
        case LIBSSH2_ERROR_SOCKET_SEND:
        case LIBSSH2_ERROR_SOCKET_RECV:
        case LIBSSH2_ERROR_SOCKET_TIMEOUT:
        case LIBSSH2_ERROR_SOCKET_DISCONNECT:
        case LIBSSH2_ERROR_CHANNEL_CLOSED:
        case LIBSSH2_ERROR_CHANNEL_EOF_SENT:
        case LIBSSH2_ERROR_CHANNEL_FAILURE:
        case LIBSSH2_ERROR_BAD_SOCKET:
            return YES;
        default:
            return NO;
    }
}

- (NSString *)unsafeDescribeSFTPFailureWithSession:(LIBSSH2_SESSION *)session
                                              sftp:(LIBSSH2_SFTP *)sftp
                                                rc:(long)rc
                                          fallback:(NSString *)fallback
{
    if (rc == LIBSSH2_ERROR_TIMEOUT || rc == LIBSSH2_ERROR_EAGAIN) {
        return @"operation timed out";
    }
    if ([self isFatalTransportError:rc]) {
        return @"connection lost";
    }
    if (rc == LIBSSH2_ERROR_SFTP_PROTOCOL && sftp) {
        unsigned long sftpErr = libssh2_sftp_last_error(sftp);
        switch (sftpErr) {
            case LIBSSH2_FX_NO_SUCH_FILE: return @"no such file or directory";
            case LIBSSH2_FX_PERMISSION_DENIED: return @"remote permission denied";
            case LIBSSH2_FX_NO_SPACE_ON_FILESYSTEM: return @"no space left on remote device";
            case LIBSSH2_FX_QUOTA_EXCEEDED: return @"disk quota exceeded";
            case LIBSSH2_FX_FAILURE: return @"remote filesystem error";
            default: break;
        }
    }
    return fallback ?: @"SFTP operation failed";
}

/// Closes an SFTP handle cleanly when transport is healthy; on a wedged or
/// errored transport, disconnects the session immediately so libssh2's
/// desynchronized SFTP state machine is never reused.
- (void)unsafeCloseSFTPHandle:(LIBSSH2_SFTP_HANDLE *)handle
                        isDir:(BOOL)isDir
             transportHealthy:(BOOL)healthy
{
    if (!handle) { return; }
    if (!healthy || !self.associatedSession || !self.isConnectedFileTransfer) {
        [self unsafeDisconnect];
        return;
    }
    NSDate *deadline = [[NSDate alloc] initWithTimeIntervalSinceNow:MIN(MAX([self.operationTimeout doubleValue], 1.0), 3.0)];
    int rc = 0;
    while (!self.destroyed) {
        rc = isDir ? libssh2_sftp_closedir(handle) : libssh2_sftp_close_handle(handle);
        if (rc == LIBSSH2_ERROR_EAGAIN) {
            if ([deadline timeIntervalSinceNow] < 0) {
                rc = LIBSSH2_ERROR_TIMEOUT;
                break;
            }
            NSRWaitForSessionSocket(self.associatedSession, self.associatedSocket, deadline, 50);
            continue;
        }
        break;
    }
    if (rc != 0 && [self isFatalTransportError:rc]) {
        [self unsafeDisconnect];
    }
}

- (void)unsafeConnectFileTransferWithCompleteBlock:(dispatch_block_t)withComplete {
    if (![self unsafeValidateSession]) {
        [self unsafeDisconnect];
        if (withComplete) withComplete();
        return;
    }
    if (!self.authenticated) {
        if (withComplete) withComplete();
        return;
    }
    LIBSSH2_SESSION *session = self.associatedSession;
    LIBSSH2_SFTP *sftp = NULL;
    long lastRC = 0;
    
    NSDate *date = [[NSDate alloc] initWithTimeIntervalSinceNow:MAX([self.operationTimeout doubleValue], 1.0)];
    while (!self.destroyed) {
        if ([date timeIntervalSinceNow] < 0) {
            lastRC = LIBSSH2_ERROR_TIMEOUT;
            libssh2_session_set_last_error(self.associatedSession, LIBSSH2_ERROR_TIMEOUT, NULL);
            break;
        }
        LIBSSH2_SFTP *sftpBuilder = libssh2_sftp_init(session);
        if (sftpBuilder) {
            libssh2_session_set_last_error(session, 0, NULL);
            sftp = sftpBuilder;
            break;
        }
        long rc = libssh2_session_last_errno(session);
        lastRC = rc;
        if (rc == LIBSSH2_ERROR_EAGAIN) {
            NSRWaitForSessionSocket(session, self.associatedSocket, date, 50);
            continue;
        }
        break;
    }
    [self unsafeReadLastError];
    if (!sftp) {
        NSString *reason = [self isFatalTransportError:lastRC]
            ? @"SFTP subsystem timed out or lost connection"
            : @"libssh2_sftp_init was not able to receive session";
        [self unsafeFileTransferSetErrorForFile:@"null" pathIsRemote:YES failureReason:reason];
        if ([self isFatalTransportError:lastRC]) {
            [self unsafeDisconnect];
        }
        if (withComplete) withComplete();
        return;
    }
    
    self.associatedFileTransfer = sftp;
    self.connectedFileTransfer = YES;
    self.privilegedFileTransfer = NO;
    NSRLog(@"libssh2_sftp_init success");
    if (withComplete) withComplete();
}

- (BOOL)unsafeConnectPrivilegedFileTransferWithSudoPassword:(nullable NSString *)password {
    if (![self unsafeValidateSession] || !self.authenticated) {
        [self unsafeFileTransferSetErrorForFile:@"sudo" pathIsRemote:YES failureReason:@"SSH session is not authenticated"];
        return NO;
    }
    if (self.associatedFileTransfer) {
        [self unsafeFileTransferCloseFor:self.associatedFileTransfer];
        self.associatedFileTransfer = NULL;
        self.connectedFileTransfer = NO;
        self.privilegedFileTransfer = NO;
    }

    LIBSSH2_SESSION *session = self.associatedSession;
    NSDate *deadline = [[NSDate alloc] initWithTimeIntervalSinceNow:MAX([self.operationTimeout doubleValue], 10.0)];

    LIBSSH2_CHANNEL *channel = NULL;
    while (true) {
        if ([deadline timeIntervalSinceNow] < 0) {
            libssh2_session_set_last_error(session, LIBSSH2_ERROR_TIMEOUT, NULL);
            break;
        }
        channel = libssh2_channel_open_session(session);
        if (channel) { break; }
        if (libssh2_session_last_errno(session) == LIBSSH2_ERROR_EAGAIN) {
            NSRWaitForSessionSocket(session, self.associatedSocket, deadline, 50);
            continue;
        }
        break;
    }
    if (!channel) {
        [self unsafeReadLastError];
        [self unsafeFileTransferSetErrorForFile:@"sudo" pathIsRemote:YES failureReason:@"Failed to open SSH channel for privileged SFTP"];
        return NO;
    }

    BOOL hasPassword = password.length > 0;
    const char *promptMarker = "__TAMIO_SUDO_PROMPT__";
    NSString *sudoCmd = hasPassword
        ? @"sh -c 'for p in /usr/lib/openssh/sftp-server /usr/libexec/openssh/sftp-server /usr/lib/ssh/sftp-server /usr/libexec/sftp-server \"$(command -v sftp-server 2>/dev/null)\"; do if [ -n \"$p\" ] && [ -x \"$p\" ]; then exec sudo -S -p \"__TAMIO_SUDO_PROMPT__\" \"$p\"; fi; done; echo \"__TAMIO_NO_SFTP_SERVER__\" >&2; exit 127'"
        : @"sh -c 'for p in /usr/lib/openssh/sftp-server /usr/libexec/openssh/sftp-server /usr/lib/ssh/sftp-server /usr/libexec/sftp-server \"$(command -v sftp-server 2>/dev/null)\"; do if [ -n \"$p\" ] && [ -x \"$p\" ]; then exec sudo -n \"$p\"; fi; done; echo \"__TAMIO_NO_SFTP_SERVER__\" >&2; exit 127'";

    int execRC = 0;
    while (true) {
        if ([deadline timeIntervalSinceNow] < 0) {
            execRC = LIBSSH2_ERROR_TIMEOUT;
            break;
        }
        execRC = libssh2_channel_exec(channel, [sudoCmd UTF8String]);
        if (execRC == LIBSSH2_ERROR_EAGAIN) {
            NSRWaitForSessionSocket(session, self.associatedSocket, deadline, 50);
            continue;
        }
        break;
    }
    if (execRC != 0) {
        LIBSSH2_CHANNEL_SHUTDOWN(channel);
        [self unsafeReadLastError];
        [self unsafeFileTransferSetErrorForFile:@"sudo" pathIsRemote:YES failureReason:@"Failed to launch sudo sftp-server"];
        return NO;
    }

    NSMutableString *stderrLog = [NSMutableString string];
    BOOL sentPassword = NO;
    NSDate *probeDeadline = [[NSDate alloc] initWithTimeIntervalSinceNow:hasPassword ? 0.6 : 0.4];
    char errBuf[512];
    while ([probeDeadline timeIntervalSinceNow] > 0 && [deadline timeIntervalSinceNow] > 0) {
        ssize_t n = libssh2_channel_read_stderr(channel, errBuf, sizeof(errBuf) - 1);
        if (n > 0) {
            errBuf[n] = '\0';
            NSString *chunk = [[NSString alloc] initWithBytes:errBuf length:(NSUInteger)n encoding:NSUTF8StringEncoding];
            if (chunk) { [stderrLog appendString:chunk]; }
            if ([stderrLog containsString:@"__TAMIO_NO_SFTP_SERVER__"]) {
                LIBSSH2_CHANNEL_SHUTDOWN(channel);
                [self unsafeFileTransferSetErrorForFile:@"sudo" pathIsRemote:YES failureReason:@"sftp-server was not found on the remote host"];
                return NO;
            }
            if (hasPassword && !sentPassword && [stderrLog containsString:@(promptMarker)]) {
                NSData *pwData = [[password stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
                NSMutableData *mutablePW = [pwData mutableCopy];
                const char *ptr = (const char *)mutablePW.bytes;
                size_t remaining = mutablePW.length;
                size_t sent = 0;
                while (sent < remaining && [deadline timeIntervalSinceNow] > 0) {
                    ssize_t w = libssh2_channel_write(channel, ptr + sent, remaining - sent);
                    if (w == LIBSSH2_ERROR_EAGAIN) {
                        NSRWaitForSessionSocket(session, self.associatedSocket, deadline, 50);
                        continue;
                    }
                    if (w < 0) { break; }
                    sent += (size_t)w;
                }
                if (mutablePW.length > 0) {
                    memset_s(mutablePW.mutableBytes, mutablePW.length, 0, mutablePW.length);
                }
                sentPassword = YES;
                [stderrLog setString:@""];
                probeDeadline = [[NSDate alloc] initWithTimeIntervalSinceNow:0.5];
                continue;
            }
            if (sentPassword && ([stderrLog containsString:@(promptMarker)] || [stderrLog localizedCaseInsensitiveContainsString:@"incorrect password"] || [stderrLog localizedCaseInsensitiveContainsString:@"sorry, try again"])) {
                LIBSSH2_CHANNEL_SHUTDOWN(channel);
                [self unsafeFileTransferSetErrorForFile:@"sudo" pathIsRemote:YES failureReason:@"Incorrect sudo password"];
                return NO;
            }
        } else if (n == LIBSSH2_ERROR_EAGAIN) {
            if (libssh2_channel_eof(channel)) { break; }
            usleep(10000);
        } else {
            break;
        }
    }

    if (libssh2_channel_eof(channel)) {
        LIBSSH2_CHANNEL_SHUTDOWN(channel);
        NSString *trimmed = [stderrLog stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        NSString *reason = trimmed.length > 0 ? trimmed : (hasPassword ? @"sudo denied privileged SFTP" : @"Sudo password required");
        [self unsafeFileTransferSetErrorForFile:@"sudo" pathIsRemote:YES failureReason:reason];
        return NO;
    }

    LIBSSH2_SFTP *sftp = NULL;
    while (true) {
        if ([deadline timeIntervalSinceNow] < 0) {
            libssh2_session_set_last_error(session, LIBSSH2_ERROR_TIMEOUT, NULL);
            break;
        }
        LIBSSH2_SFTP *sftpBuilder = libssh2_sftp_init_with_channel(session, channel);
        if (sftpBuilder) {
            libssh2_session_set_last_error(session, 0, NULL);
            sftp = sftpBuilder;
            break;
        }
        long rc = libssh2_session_last_errno(session);
        if (rc == LIBSSH2_ERROR_EAGAIN) {
            NSRWaitForSessionSocket(session, self.associatedSocket, deadline, 50);
            continue;
        }
        break;
    }
    [self unsafeReadLastError];
    if (!sftp) {
        NSString *trimmed = [stderrLog stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        NSString *reason = trimmed.length > 0 ? trimmed : @"Could not start privileged SFTP over sudo";
        [self unsafeFileTransferSetErrorForFile:@"sudo" pathIsRemote:YES failureReason:reason];
        return NO;
    }

    self.associatedFileTransfer = sftp;
    self.connectedFileTransfer = YES;
    self.privilegedFileTransfer = YES;
    NSRLog(@"privileged sudo SFTP init success");
    return YES;
}

- (nullable LIBSSH2_SFTP_HANDLE*)unsafeFileTransferOpenDirHandlerWithSession:(LIBSSH2_SESSION*)session
                                                                    withSFTP:(LIBSSH2_SFTP*)sftp
                                                                    withPath:(NSString*)path
{
    LIBSSH2_SFTP_HANDLE *handler = NULL;
    long lastRC = 0;
    NSDate *date = [[NSDate alloc] initWithTimeIntervalSinceNow:MAX([self.operationTimeout doubleValue], 1.0)];
    while (!self.destroyed) {
        if ([date timeIntervalSinceNow] < 0) {
            lastRC = LIBSSH2_ERROR_TIMEOUT;
            libssh2_session_set_last_error(session, LIBSSH2_ERROR_TIMEOUT, NULL);
            break;
        }
        const char *cpath = [path UTF8String];
        LIBSSH2_SFTP_HANDLE *handlerBuilder = libssh2_sftp_open_ex(sftp,
                                                                   cpath,
                                                                   (unsigned int)strlen(cpath),
                                                                   0,
                                                                   0,
                                                                   LIBSSH2_SFTP_OPENDIR);
        if (handlerBuilder) {
            libssh2_session_set_last_error(session, 0, NULL);
            handler = handlerBuilder;
            break;
        }
        long rc = libssh2_session_last_errno(session);
        lastRC = rc;
        if (rc == LIBSSH2_ERROR_EAGAIN) {
            NSRWaitForSessionSocket(session, self.associatedSocket, date, 50);
            continue;
        }
        break;
    }
    [self unsafeReadLastError];
    if (!handler) {
        NSString *reason = [self unsafeDescribeSFTPFailureWithSession:session
                                                                 sftp:sftp
                                                                   rc:lastRC
                                                             fallback:@"remote permission denied"];
        [self unsafeFileTransferSetErrorForFile:path pathIsRemote:YES failureReason:reason];
        if ([self isFatalTransportError:lastRC]) {
            [self unsafeDisconnect];
        }
    }
    return handler;
}

- (nullable LIBSSH2_SFTP_HANDLE*)unsafeFileTransferOpenFileHandlerWithSession:(LIBSSH2_SESSION*)session
                                                                     withSFTP:(LIBSSH2_SFTP*)sftp
                                                                     withPath:(NSString*)path
                                                                     withFlag:(unsigned long)flags
                                                                     withMode:(long)mode
{
    LIBSSH2_SFTP_HANDLE *handler = NULL;
    long lastRC = 0;
    NSDate *date = [[NSDate alloc] initWithTimeIntervalSinceNow:MAX([self.operationTimeout doubleValue], 1.0)];
    while (!self.destroyed) {
        if ([date timeIntervalSinceNow] < 0) {
            lastRC = LIBSSH2_ERROR_TIMEOUT;
            libssh2_session_set_last_error(session, LIBSSH2_ERROR_TIMEOUT, NULL);
            break;
        }
        const char *cpath = [path UTF8String];
        /*
         by using c path and strlen, utf8 char set with multi length will have the right space
         
         (lldb) po [path length];
         25

         (lldb) po strlen(cpath)
         29
         */
        LIBSSH2_SFTP_HANDLE *handlerBuilder = libssh2_sftp_open_ex(sftp,
                                                                   cpath,
                                                                   (unsigned int)strlen(cpath),
                                                                   flags,
                                                                   mode,
                                                                   LIBSSH2_SFTP_OPENFILE);
        if (handlerBuilder) {
            libssh2_session_set_last_error(session, 0, NULL);
            handler = handlerBuilder;
            break;
        }
        long rc = libssh2_session_last_errno(session);
        lastRC = rc;
        if (rc == LIBSSH2_ERROR_EAGAIN) {
            NSRWaitForSessionSocket(session, self.associatedSocket, date, 50);
            continue;
        }
        break;
    }
    [self unsafeReadLastError];
    if (!handler) {
        NSString *reason = [self unsafeDescribeSFTPFailureWithSession:session
                                                                 sftp:sftp
                                                                   rc:lastRC
                                                             fallback:@"remote permission denied"];
        [self unsafeFileTransferSetErrorForFile:path pathIsRemote:YES failureReason:reason];
        if ([self isFatalTransportError:lastRC]) {
            [self unsafeDisconnect];
        }
    }
    return handler;
}

- (nullable NSArray<NSRemoteFile*>*)unsafeGetDirFileListAt:(NSString*)withDirPath {
    if (![self unsafeValidateSessionSFTP]) {
        [self unsafeFileTransferSetErrorForFile:withDirPath pathIsRemote:YES failureReason:@"connection broken"];
        return NULL;
    }
    LIBSSH2_SESSION *session = self.associatedSession;
    LIBSSH2_SFTP *sftp = self.associatedFileTransfer;
    LIBSSH2_SFTP_HANDLE *handle = [self unsafeFileTransferOpenDirHandlerWithSession:session
                                                                           withSFTP:sftp
                                                                           withPath:withDirPath];
    if (!handle) {
        return NULL;
    }
    
    NSArray *ignoredFiles = @[@".", @".."];
    NSMutableArray *contents = [NSMutableArray array];
    
    long long rc = 0;
    BOOL transportHealthy = YES;
    do {
        char buffer[512];
        memset(buffer, 0, sizeof(buffer));
        LIBSSH2_SFTP_ATTRIBUTES fileAttributes = { 0 };
        NSDate *date = [[NSDate alloc] initWithTimeIntervalSinceNow:MAX([self.operationTimeout doubleValue], 1.0)];
        while (!self.destroyed) {
            if ([date timeIntervalSinceNow] < 0) {
                rc = LIBSSH2_ERROR_TIMEOUT;
                libssh2_session_set_last_error(session, LIBSSH2_ERROR_TIMEOUT, NULL);
                break;
            }
            rc = libssh2_sftp_readdir(handle, buffer, sizeof(buffer), &fileAttributes);
            if (rc >= 0) { break; } // read success
            if (rc == LIBSSH2_ERROR_EAGAIN) {
                NSRWaitForSessionSocket(session, self.associatedSocket, date, 50);
                continue;
            }
            break;
        }
        if (self.destroyed) {
            rc = LIBSSH2_ERROR_SOCKET_DISCONNECT;
            break;
        }
        if (rc > 0) {
            NSString *fileName = [[NSString alloc] initWithBytes:buffer length:rc encoding:NSUTF8StringEncoding];
            if (![ignoredFiles containsObject:fileName]) {
                // Append a "/" at the end of all directories
                NSRemoteFile *file = [[NSRemoteFile alloc] initWithFilename:fileName];
                [file populateAttributes:fileAttributes];
                [contents addObject:file];
            }
        }
    } while (rc > 0);

    if (rc < 0 && [self isFatalTransportError:(long)rc]) {
        transportHealthy = NO;
    }
    [self unsafeCloseSFTPHandle:handle isDir:YES transportHealthy:transportHealthy];
    if (rc < 0) {
        NSString *reason = [self unsafeDescribeSFTPFailureWithSession:session
                                                                 sftp:transportHealthy ? sftp : NULL
                                                                   rc:(long)rc
                                                             fallback:[NSString stringWithFormat:@"unable to read directory, libssh2 returns error %lld", rc]];
        [self unsafeFileTransferSetErrorForFile:withDirPath pathIsRemote:YES failureReason:reason];
        return NULL;
    }
    [contents sortUsingDescriptors: @[
        [NSSortDescriptor sortDescriptorWithKey:@"name" ascending:YES]
    ]];
    return contents;
}

- (nullable NSRemoteFile*)unsafeGetFileInfo:(NSString*)atPath
{
    if (![self unsafeValidateSessionSFTP]) {
        [self unsafeFileTransferSetErrorForFile:atPath pathIsRemote:YES failureReason:@"connection broken"];
        return NULL;
    }
    LIBSSH2_SESSION *session = self.associatedSession;
    LIBSSH2_SFTP *sftp = self.associatedFileTransfer;
    const char *cpath = [atPath UTF8String];
    unsigned int cpathLen = (unsigned int)strlen(cpath);

    LIBSSH2_SFTP_ATTRIBUTES fileAttributes = { 0 };
    BOOL statSuccess = NO;
    ssize_t lastRC = 0;
    NSDate *date = [[NSDate alloc] initWithTimeIntervalSinceNow:MAX([self.operationTimeout doubleValue], 1.0)];
    while (!self.destroyed) {
        if ([date timeIntervalSinceNow] < 0) {
            lastRC = LIBSSH2_ERROR_TIMEOUT;
            libssh2_session_set_last_error(session, LIBSSH2_ERROR_TIMEOUT, NULL);
            break;
        }
        ssize_t rc = libssh2_sftp_stat_ex(sftp, cpath, cpathLen, LIBSSH2_SFTP_STAT, &fileAttributes);
        lastRC = rc;
        if (rc == LIBSSH2_ERROR_EAGAIN) {
            NSRWaitForSessionSocket(session, self.associatedSocket, date, 50);
            continue;
        }
        if (rc == 0) {
            statSuccess = YES;
            break;
        }
        break;
    }

    [self unsafeReadLastError];
    if (!statSuccess) {
        BOOL transportHealthy = ![self isFatalTransportError:(long)lastRC];
        NSString *reason = [self unsafeDescribeSFTPFailureWithSession:session
                                                                 sftp:transportHealthy ? sftp : NULL
                                                                   rc:(long)lastRC
                                                             fallback:@"remote permission denied"];
        [self unsafeFileTransferSetErrorForFile:atPath pathIsRemote:YES failureReason:reason];
        if (!transportHealthy) {
            [self unsafeDisconnect];
        }
        return NULL;
    }
    NSRemoteFile *file = [[NSRemoteFile alloc] initWithFilename:atPath.lastPathComponent];
    [file populateAttributes:fileAttributes];
    return file;
}

- (nullable NSString *)unsafeRealPathAt:(NSString *)atPath {
    if (![self unsafeValidateSessionSFTP]) {
        return NULL;
    }
    LIBSSH2_SESSION *session = self.associatedSession;
    LIBSSH2_SFTP *sftp = self.associatedFileTransfer;
    const char *cpath = [atPath UTF8String];
    unsigned int cpathLen = (unsigned int)strlen(cpath);
    char target[4096];
    int rc = 0;
    NSDate *date = [[NSDate alloc] initWithTimeIntervalSinceNow:MAX([self.operationTimeout doubleValue], 1.0)];
    while (!self.destroyed) {
        if ([date timeIntervalSinceNow] < 0) {
            rc = LIBSSH2_ERROR_TIMEOUT;
            libssh2_session_set_last_error(session, LIBSSH2_ERROR_TIMEOUT, NULL);
            break;
        }
        rc = libssh2_sftp_symlink_ex(sftp, cpath, cpathLen, target, sizeof(target), LIBSSH2_SFTP_REALPATH);
        if (rc == LIBSSH2_ERROR_EAGAIN) {
            NSRWaitForSessionSocket(session, self.associatedSocket, date, 50);
            continue;
        }
        break;
    }
    [self unsafeReadLastError];
    if (rc <= 0) {
        if (rc < 0 && [self isFatalTransportError:(long)rc]) {
            [self unsafeDisconnect];
        }
        return NULL;
    }
    return [[NSString alloc] initWithBytes:target length:(NSUInteger)rc encoding:NSUTF8StringEncoding];
}

- (BOOL)unsafeUploadForFile:(NSString*)atPath
                toDirectory:(NSString*)toDirectory
                      named:(nullable NSString*)name
                 onProgress:(NSRemoteFileTransferProgressBlock _Nonnull)onProgress
    withContinuationHandler:(BOOL (^)(void))continuationBlock
{
    NSString *localPath = [atPath stringByExpandingTildeInPath];
    NSURL *localFile = [[NSURL alloc] initFileURLWithPath:localPath];
    NSURL *remoteFile = [[NSURL alloc] initFileURLWithPath:toDirectory];
    remoteFile = [remoteFile URLByAppendingPathComponent:name ?: localFile.lastPathComponent];
    
//    NSRLog(@"uploading %@ to %@", localFile.path, remoteFile.path);
    
    BOOL isDir = NO;
    BOOL exists = [[NSFileManager defaultManager] fileExistsAtPath:localFile.path isDirectory:&isDir];
    if (!exists) {
        [self unsafeFileTransferSetErrorForFile:localFile.path pathIsRemote:NO failureReason:@"file not found"];
        return NO;
    }
    
    if (![self unsafeValidateSession]) { return NO; }
    LIBSSH2_SESSION *session = self.associatedSession;
    
    if (isDir) {
        [self unsafeFileTransferSetErrorForFile:localFile.path
                                   pathIsRemote:NO
                                  failureReason:@"this function does not support upload directory"];
        return NO;
    }
//    NSRLog(@"requesting upload file at %@ to %@", localFile.path, remoteFile.path);
    FILE *f = fopen([localFile.path UTF8String], "rb");
    if (!f) {
        [self unsafeFileTransferSetErrorForFile:localFile.path pathIsRemote:NO failureReason:@"failed to read"];
        return NO;
    }
    struct stat fi;
    memset(&fi, 0, sizeof(fi));
    if (stat([localFile.path UTF8String], &fi) != 0) {
        fclose(f);
        [self unsafeFileTransferSetErrorForFile:localFile.path pathIsRemote:NO failureReason:@"failed to read"];
        return NO;
    }
    if (self.isConnectedFileTransfer && self.associatedFileTransfer != NULL) {
        LIBSSH2_SFTP *sftp = self.associatedFileTransfer;
        LIBSSH2_SFTP_HANDLE *sftpHandle = [self unsafeFileTransferOpenFileHandlerWithSession:session
                                                                                    withSFTP:sftp
                                                                                    withPath:remoteFile.path
                                                                                    withFlag:(LIBSSH2_FXF_WRITE | LIBSSH2_FXF_CREAT | LIBSSH2_FXF_TRUNC)
                                                                                    withMode:(fi.st_mode & 0777) ?: 0644];
        if (!sftpHandle) {
            fclose(f);
            return NO;
        }
        NSDate *begin = [[NSDate alloc] init];
        NSDate *previousProgressSent = [[NSDate alloc] initWithTimeIntervalSince1970:0];
        char *buff = (char *)malloc(SFTP_BUFFER_SIZE);
        if (!buff) {
            fclose(f);
            [self unsafeCloseSFTPHandle:sftpHandle isDir:NO transportHealthy:YES];
            [self unsafeFileTransferSetErrorForFile:localFile.path pathIsRemote:NO failureReason:@"failed to allocate transfer buffer"];
            return NO;
        }
        long long total_size = fi.st_size;
        long long sent_size = 0;
        BOOL writeOK = YES;
        BOOL transportHealthy = YES;
        ssize_t lastRC = 0;
        size_t bufOffset = 0;
        size_t bufEnd = 0;
        BOOL eofReached = NO;
        NSTimeInterval stallTimeout = [self transferStallTimeout];
        NSDate *stallDate = [[NSDate alloc] initWithTimeIntervalSinceNow:stallTimeout];
        nsremoteshell_activity_begin();
        // Sliding-window feed with a read-head cursor: keep at least half of
        // the 512 KiB buffer filled so libssh2's SFTP write pipeline stays
        // saturated without memmove'ing the remaining tail on every write.
        while (!self.destroyed) {
            if (continuationBlock && !continuationBlock()) { writeOK = NO; transportHealthy = NO; break; }
            if (!self.isConnectedFileTransfer) { writeOK = NO; transportHealthy = NO; break; }
            size_t available = bufEnd - bufOffset;
            if (!eofReached && available < SFTP_BUFFER_SIZE / 2) {
                if (bufOffset > 0) {
                    if (available > 0) {
                        memmove(buff, buff + bufOffset, available);
                    }
                    bufOffset = 0;
                    bufEnd = available;
                }
                size_t nread = fread(buff + bufEnd, 1, SFTP_BUFFER_SIZE - bufEnd, f);
                if (nread > 0) {
                    bufEnd += nread;
                } else {
                    if (ferror(f)) { writeOK = NO; break; }
                    eofReached = YES;
                }
                available = bufEnd - bufOffset;
            }
            if (available == 0) { break; }
            ssize_t rc = libssh2_sftp_write(sftpHandle, buff + bufOffset, available);
            if (rc == LIBSSH2_ERROR_EAGAIN) {
                if ([stallDate timeIntervalSinceNow] < 0) {
                    lastRC = LIBSSH2_ERROR_TIMEOUT;
                    libssh2_session_set_last_error(session, LIBSSH2_ERROR_TIMEOUT, NULL);
                    writeOK = NO;
                    transportHealthy = NO;
                    break;
                }
                NSRWaitForSessionSocket(session, self.associatedSocket, stallDate, 50);
                continue;
            }
            if (rc < 0) {
                lastRC = rc;
                writeOK = NO;
                transportHealthy = ![self isFatalTransportError:(long)rc];
                break;
            }
            if (rc > 0) {
                sent_size += rc;
                bufOffset += (size_t)rc;
                if (bufOffset == bufEnd) {
                    bufOffset = 0;
                    bufEnd = 0;
                }
                stallDate = [[NSDate alloc] initWithTimeIntervalSinceNow:stallTimeout];
            }
            if (onProgress) {
                NSDate *now = [[NSDate alloc] init];
                if ([now timeIntervalSinceDate:previousProgressSent] > 0.1) {
                    previousProgressSent = now;
                    NSTimeInterval interval = [now timeIntervalSinceDate:begin];
                    double speed = interval > 0 ? (sent_size / interval) : 0;
                    NSProgress *progress = [[NSProgress alloc] init];
                    [progress setTotalUnitCount:total_size];
                    [progress setCompletedUnitCount:sent_size];
                    dispatch_async(dispatch_get_main_queue(), ^{
                        onProgress(atPath, progress, speed);
                    });
                }
            }
        }
        nsremoteshell_activity_end();
        free(buff);
        fclose(f);
        [self unsafeReadLastError];
        NSString *failureReason = nil;
        if (!writeOK || sent_size != total_size) {
            failureReason = lastRC < 0
                ? [self unsafeDescribeSFTPFailureWithSession:session
                                                        sftp:transportHealthy ? sftp : NULL
                                                          rc:(long)lastRC
                                                    fallback:@"transport sent did not write enough data"]
                : @"transport sent did not write enough data";
        }
        [self unsafeCloseSFTPHandle:sftpHandle isDir:NO transportHealthy:transportHealthy];
        if (failureReason) {
            [self unsafeFileTransferSetErrorForFile:remoteFile.path pathIsRemote:YES failureReason:failureReason];
            return NO;
        }
        if (onProgress) {
            NSProgress *progress = [[NSProgress alloc] init];
            [progress setTotalUnitCount:total_size];
            [progress setCompletedUnitCount:total_size];
            NSTimeInterval interval = [[[NSDate alloc] init] timeIntervalSinceDate:begin];
            double speed = interval > 0 ? (sent_size / interval) : 0;
            dispatch_async(dispatch_get_main_queue(), ^{
                onProgress(atPath, progress, speed);
            });
        }
        return YES;
    }
    LIBSSH2_CHANNEL *channel = NULL;
    NSDate *date = [[NSDate alloc] initWithTimeIntervalSinceNow:[self.operationTimeout intValue]];
    while (true) {
        if ([date timeIntervalSinceNow] < 0) {
            libssh2_session_set_last_error(session, LIBSSH2_ERROR_TIMEOUT, NULL);
            break;
        }
        LIBSSH2_CHANNEL *channelBuilder = libssh2_scp_send64(session,
                                                             [remoteFile.path UTF8String],
                                                             fi.st_mode & 0777,
                                                             (unsigned long)fi.st_size,
                                                             0,
                                                             0);
        if (channelBuilder) {
            libssh2_session_set_last_error(session, 0, NULL);
            channel = channelBuilder;
            break;
        }
        long rc = libssh2_session_last_errno(session);
        if (rc == LIBSSH2_ERROR_EAGAIN) {
            NSRWaitForSessionSocket(session, self.associatedSocket, date, 50);
            continue;
        }
        break;
    }
    [self unsafeReadLastError];
    if (!channel) {
        [self unsafeFileTransferSetErrorForFile:localFile.path pathIsRemote:NO failureReason:@"remote permission denied"];
        return NO;
    }
    
    NSDate *begin = [[NSDate alloc] init];
    NSDate *previousProgressSent = [[NSDate alloc] initWithTimeIntervalSince1970:0];
    
    // 128k per transfer does not belong on the event loop thread stack
    char *buff = (char*)malloc(SFTP_BUFFER_SIZE);
    if (!buff) {
        fclose(f);
        LIBSSH2_CHANNEL_SHUTDOWN(channel);
        [self unsafeFileTransferSetErrorForFile:localFile.path pathIsRemote:NO failureReason:@"failed to allocate transfer buffer"];
        return NO;
    }
    size_t read_size;
    char *ptr;
    NSUInteger sent_size = 0;
    NSUInteger total_size = fi.st_size;
    while (sent_size < total_size) {
        if (continuationBlock && !continuationBlock()) { break; }
        if (!self.isConnectedFileTransfer) { break; }
        read_size = fread(buff, 1, SFTP_BUFFER_SIZE, f);
        if (read_size <= 0) {
            break; // done or error
        }
        ptr = buff;
        long long rc = LIBSSH2_ERROR_EAGAIN;
        date = [[NSDate alloc] initWithTimeIntervalSinceNow:[self.operationTimeout intValue]];
        while (rc == LIBSSH2_ERROR_EAGAIN || read_size) {
            if ([date timeIntervalSinceNow] < 0) {
                libssh2_session_set_last_error(session, LIBSSH2_ERROR_TIMEOUT, NULL);
                rc = LIBSSH2_ERROR_TIMEOUT;
                break;
            }
            rc = libssh2_channel_write(channel, ptr, read_size);
            if (rc == LIBSSH2_ERROR_EAGAIN) {
                NSRWaitForSessionSocket(session, self.associatedSocket, date, 50);
                continue;
            } else if (rc > 0) {
                // rc indicates how many bytes were written this time
                sent_size += rc;
                ptr += rc;
                read_size -= rc;
            } else {
                // has error
                break;
            }
        };
        if (rc < 0 && rc != LIBSSH2_ERROR_EAGAIN) {
            break;
        }
        if (onProgress && [previousProgressSent timeIntervalSinceNow] < -0.2) {
            previousProgressSent = [[NSDate alloc] init];
            NSTimeInterval interval = [[[NSDate alloc] init] timeIntervalSinceDate:begin];
            double speed = 0;
            if (interval != 0) {
                speed = sent_size / interval;
            }
            NSProgress *progress = [[NSProgress alloc] init];
            [progress setTotalUnitCount:total_size];
            [progress setCompletedUnitCount:sent_size];
            dispatch_async(dispatch_get_main_queue(), ^{
                onProgress(atPath, progress, speed);
            });
        }
    };
    free(buff);
    [self unsafeReadLastError];
    
    if (sent_size < total_size) {
        [self unsafeFileTransferSetErrorForFile:localFile.path
                                   pathIsRemote:NO
                                  failureReason:@"transport sent did not write enough data"];
    }
    
    fclose(f);
    LIBSSH2_CHANNEL_SHUTDOWN(channel);
//    NSRLog(@"upload %@ to %@ done", localFile.path, remoteFile.path);
    if (onProgress) {
        NSProgress *progress = [[NSProgress alloc] init];
        [progress setTotalUnitCount:total_size];
        [progress setCompletedUnitCount:total_size];
        NSTimeInterval interval = [[[NSDate alloc] init] timeIntervalSinceDate:begin];
        double speed = 0;
        if (interval != 0) {
            speed = sent_size / interval;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            onProgress(atPath, progress, speed);
        });
    }
    return sent_size == total_size;
}

- (BOOL)unsafeUploadRecursiveForFile:(NSString*)atPath
                         toDirectory:(NSString*)toDirectory
                               named:(nullable NSString*)name
                          onProgress:(NSRemoteFileTransferProgressBlock _Nonnull)onProgress
             withContinuationHandler:(BOOL (^)(void))continuationBlock
                               depth:(int)depth
{
    @autoreleasepool {
        if (depth > SFTP_RECURSIVE_DEPTH) {
            [self unsafeFileTransferSetErrorForFile:atPath pathIsRemote:NO failureReason:@"too many items inside dir"];
            return NO;
        }
        if (continuationBlock && !continuationBlock()) {
            [self unsafeFileTransferSetErrorForFile:atPath pathIsRemote:NO failureReason:@"user cancel"];
            return NO;
        }
        BOOL isDir = NO;
        BOOL exists = [NSFileManager.defaultManager fileExistsAtPath:atPath isDirectory:&isDir];
        if (!exists) {
            [self unsafeFileTransferSetErrorForFile:atPath pathIsRemote:NO failureReason:@"file not found"];
            return NO;
        }
        
        if (isDir) {
            NSError *error = NULL;
            NSArray *content = [NSFileManager.defaultManager contentsOfDirectoryAtPath:atPath
                                                                                 error:&error];
            if (error) {
                [self unsafeFileTransferSetErrorForFile:atPath pathIsRemote:NO failureReason:@"permission denied"];
                return NO;
            }
            NSURL *localBase = [[NSURL alloc] initFileURLWithPath:atPath];
            NSURL *remoteBase = [[[NSURL alloc] initFileURLWithPath:toDirectory]
                                 URLByAppendingPathComponent:name ?: localBase.lastPathComponent];
            // now create dir on remote
            if (![self unsafeCreateDirAndWait:remoteBase.path]) {
                [self unsafeFileTransferSetErrorForFile:remoteBase.path pathIsRemote:YES failureReason:@"remote permission denied"];
                return NO;
            }
            for (NSString *file in content) {
                NSURL *atPath = [localBase URLByAppendingPathComponent:file];
                NSURL *toDir = remoteBase;
                BOOL ret = [self unsafeUploadRecursiveForFile:atPath.path
                                                  toDirectory:toDir.path
                                                        named:nil
                                                   onProgress:onProgress
                                      withContinuationHandler:continuationBlock
                                                        depth:depth + 1];
                if (!ret) { return NO; }
            }
            return YES;
        } else {
            return [self unsafeUploadForFile:atPath
                                 toDirectory:toDirectory
                                       named:name
                                  onProgress:onProgress
                     withContinuationHandler:continuationBlock];
        }
    }
}

- (BOOL)unsafeDeleteForFile:(NSString*)atPath
          withProgressBlock:(NSRemoteFileDeleteProgressBlock _Nonnull)onProgress
    withContinuationHandler:(BOOL (^)(void))continuationBlock
{
    if (![atPath hasPrefix:@"/"] || atPath.length < 1) {
        [self unsafeFileTransferSetErrorForFile:atPath pathIsRemote:YES failureReason:@"invalid parameters"];
        return NO;
    }
    
#if DEBUG
    assert(atPath.length > 1);
#endif
    
    if (![self unsafeValidateSessionSFTP]) { return NO; }
    LIBSSH2_SESSION *session = self.associatedSession;
    LIBSSH2_SFTP *sftp = self.associatedFileTransfer;
//    NSRLog(@"removing file %@", atPath);
    
    return [self unsafeDeleteRecursivelyForPathAndReturnContinue:atPath
                                                       knownFile:nil
                                                     withSession:session
                                         withFileTransferHandler:sftp
                                                           depth:0
                                               withProgressBlock:onProgress
                                         withContinuationHandler:continuationBlock];
}

- (BOOL)unsafeCreateDirAndWait:(NSString*)atPath
{
    if (![atPath hasPrefix:@"/"] || atPath.length < 1) {
        [self unsafeFileTransferSetErrorForFile:atPath pathIsRemote:YES failureReason:@"invalid parameter"];
        return NO;
    }
    
#if DEBUG
    assert(atPath.length > 1);
#endif
    
    if (![self unsafeValidateSessionSFTP]) {
        [self unsafeFileTransferSetErrorForFile:atPath pathIsRemote:YES failureReason:@"connection broken"];
        return NO;
    }
    LIBSSH2_SESSION *session = self.associatedSession;
    LIBSSH2_SFTP *sftp = self.associatedFileTransfer;
//    NSRLog(@"creating dir %@", atPath);
    
    // before we create, ask to check if already exists
    NSRemoteFile *file = [self unsafeGetFileInfo:atPath];
    if (file) {
        if (file.isDirectory) { return YES; } // already exists
        // otherwise error later on
    }
    if (![self unsafeValidateSessionSFTP]) {
        return NO;
    }
    session = self.associatedSession;
    sftp = self.associatedFileTransfer;
    
    NSDate *date = [[NSDate alloc] initWithTimeIntervalSinceNow:MAX([self.operationTimeout doubleValue], 1.0)];
    long long rc = 0;
    while (!self.destroyed) {
        if ([date timeIntervalSinceNow] < 0) {
            rc = LIBSSH2_ERROR_TIMEOUT;
            libssh2_session_set_last_error(session, LIBSSH2_ERROR_TIMEOUT, NULL);
            break;
        }
        int mode = 0
        | LIBSSH2_SFTP_S_IRWXU
        | LIBSSH2_SFTP_S_IRGRP
        | LIBSSH2_SFTP_S_IXGRP
        | LIBSSH2_SFTP_S_IROTH
        | LIBSSH2_SFTP_S_IXOTH;
        const char *cpath = [atPath UTF8String];
        rc = libssh2_sftp_mkdir_ex(sftp, cpath, (unsigned int)strlen(cpath), mode);
        if (rc == LIBSSH2_ERROR_EAGAIN) {
            NSRWaitForSessionSocket(session, self.associatedSocket, date, 50);
            continue;
        }
        break;
    }
    [self unsafeReadLastError];
    if (rc != 0) {
        NSString *reason = [self unsafeDescribeSFTPFailureWithSession:session
                                                                 sftp:sftp
                                                                   rc:(long)rc
                                                             fallback:@"remote permission denied"];
        [self unsafeFileTransferSetErrorForFile:atPath pathIsRemote:YES failureReason:reason];
        if ([self isFatalTransportError:(long)rc]) {
            [self unsafeDisconnect];
        }
        return NO;
    }
    return YES;
}

- (BOOL)unsafeDeleteRecursivelyForPathAndReturnContinue:(NSString*)atPath
                                              knownFile:(nullable NSRemoteFile *)knownFile
                                            withSession:(LIBSSH2_SESSION*)session
                                withFileTransferHandler:(LIBSSH2_SFTP*)sftp
                                                  depth:(int)depth
                                      withProgressBlock:(NSRemoteFileDeleteProgressBlock _Nonnull)onProgress
                                withContinuationHandler:(BOOL (^)(void))continuationBlock
{
    if (depth > SFTP_RECURSIVE_DEPTH) {
        [self unsafeFileTransferSetErrorForFile:atPath pathIsRemote:YES failureReason:@"too many items inside dir"];
        return NO;
    }
    if (continuationBlock && !continuationBlock()) {
        [self unsafeFileTransferSetErrorForFile:atPath pathIsRemote:YES failureReason:@"user cancel"];
        return NO;
    }
    
    // Reuse directory-listing metadata for children instead of issuing an
    // extra SFTP stat round trip per file.
    NSRemoteFile *file = knownFile ?: [self unsafeGetFileInfo:atPath];
    if (![self unsafeValidateSessionSFTP]) { return NO; }
    session = self.associatedSession;
    sftp = self.associatedFileTransfer;
    if (file && file.isDirectory && !file.isLink) {
        NSURL *curr = [[NSURL alloc] initFileURLWithPath:atPath];
        NSArray<NSRemoteFile*> *array = [self unsafeGetDirFileListAt:curr.path];
        if (![self unsafeValidateSessionSFTP]) { return NO; }
        for (NSRemoteFile *child in array) {
            NSURL *res = [curr URLByAppendingPathComponent:child.name];
            BOOL ret = [self unsafeDeleteRecursivelyForPathAndReturnContinue:res.path
                                                                   knownFile:child
                                                                 withSession:session
                                                     withFileTransferHandler:sftp
                                                                       depth:depth + 1
                                                           withProgressBlock:onProgress
                                                     withContinuationHandler:continuationBlock];
            if (!ret) { return NO; }
        }
//        NSRLog(@"calling rmdir at %@", atPath);
        if (onProgress) {
            dispatch_async(dispatch_get_main_queue(), ^{
                onProgress(atPath);
            });
        }
        NSDate *date = [[NSDate alloc] initWithTimeIntervalSinceNow:MAX([self.operationTimeout doubleValue], 1.0)];
        long long rc = 0;
        while (!self.destroyed) {
            if ([date timeIntervalSinceNow] < 0) {
                rc = LIBSSH2_ERROR_TIMEOUT;
                libssh2_session_set_last_error(session, LIBSSH2_ERROR_TIMEOUT, NULL);
                break;
            }
            const char *cpath = [atPath UTF8String];
            rc = libssh2_sftp_rmdir_ex(sftp, cpath, (unsigned int)strlen(cpath));
            if (rc == LIBSSH2_ERROR_EAGAIN) {
                NSRWaitForSessionSocket(session, self.associatedSocket, date, 50);
                continue;
            }
            break;
        }
        [self unsafeReadLastError];
        if (rc != 0) {
            NSString *reason = [self unsafeDescribeSFTPFailureWithSession:session
                                                                     sftp:sftp
                                                                       rc:(long)rc
                                                                 fallback:@"remote permission denied"];
            [self unsafeFileTransferSetErrorForFile:atPath pathIsRemote:YES failureReason:reason];
            if ([self isFatalTransportError:(long)rc]) {
                [self unsafeDisconnect];
            }
            return NO;
        }
        return YES;
    } else {
//        NSRLog(@"calling unlink at %@", atPath);
        if (onProgress) {
            dispatch_async(dispatch_get_main_queue(), ^{
                onProgress(atPath);
            });
        }
        NSDate *date = [[NSDate alloc] initWithTimeIntervalSinceNow:MAX([self.operationTimeout doubleValue], 1.0)];
        long long rc = 0;
        while (!self.destroyed) {
            if ([date timeIntervalSinceNow] < 0) {
                rc = LIBSSH2_ERROR_TIMEOUT;
                libssh2_session_set_last_error(session, LIBSSH2_ERROR_TIMEOUT, NULL);
                break;
            }
            const char *cpath = [atPath UTF8String];
            rc = libssh2_sftp_unlink_ex(sftp, cpath, (unsigned int)strlen(cpath));
            if (rc == LIBSSH2_ERROR_EAGAIN) {
                NSRWaitForSessionSocket(session, self.associatedSocket, date, 50);
                continue;
            }
            break;
        }
        [self unsafeReadLastError];
        if (rc != 0) {
            NSString *reason = [self unsafeDescribeSFTPFailureWithSession:session
                                                                     sftp:sftp
                                                                       rc:(long)rc
                                                                 fallback:@"remote permission denied"];
            [self unsafeFileTransferSetErrorForFile:atPath pathIsRemote:YES failureReason:reason];
            if ([self isFatalTransportError:(long)rc]) {
                [self unsafeDisconnect];
            }
            return NO;
        }
        return YES;
    }
}

- (BOOL)unsafeDownloadFromFileAndWait:(NSString*)atFullPath // full path
                          toLocalPath:(NSString*)toFullPath // full path
                           onProgress:(NSRemoteFileTransferProgressBlock)onProgress
              withContinuationHandler:(BOOL (^)(void))continuationBlock
{
    // we are not in charge to fix any stuff related to path
    // we are called from ourselves
    NSString *atPath = atFullPath;
    NSURL *localFile = [[NSURL alloc] initFileURLWithPath:toFullPath];
    NSURL *remoteFile = [[NSURL alloc] initFileURLWithPath:atFullPath];
    
    if (![self unsafeValidateSessionSFTP]) {
        [self unsafeFileTransferSetErrorForFile:atFullPath pathIsRemote:YES failureReason:@"broken connection"];
        return NO;
    }
    LIBSSH2_SESSION *session = self.associatedSession;
    LIBSSH2_SFTP *sftp = self.associatedFileTransfer;
    LIBSSH2_SFTP_HANDLE *handle = [self unsafeFileTransferOpenFileHandlerWithSession:session
                                                                            withSFTP:sftp
                                                                            withPath:atPath
                                                                            withFlag:LIBSSH2_FXF_READ
                                                                            withMode:0];
    if (!handle) {
        return NO;
    }

    LIBSSH2_SFTP_ATTRIBUTES attrs;
    memset(&attrs, 0, sizeof(attrs));
    NSDate *date = [[NSDate alloc] initWithTimeIntervalSinceNow:MAX([self.operationTimeout doubleValue], 1.0)];
    int statRC = -1;
    while (!self.destroyed) {
        if ([date timeIntervalSinceNow] < 0) {
            statRC = LIBSSH2_ERROR_TIMEOUT;
            libssh2_session_set_last_error(session, LIBSSH2_ERROR_TIMEOUT, NULL);
            break;
        }
        statRC = libssh2_sftp_fstat_ex(handle, &attrs, 0);
        if (statRC == LIBSSH2_ERROR_EAGAIN) {
            NSRWaitForSessionSocket(session, self.associatedSocket, date, 50);
            continue;
        }
        break;
    }
    if (statRC != 0 && [self isFatalTransportError:statRC]) {
        [self unsafeCloseSFTPHandle:handle isDir:NO transportHealthy:NO];
        [self unsafeFileTransferSetErrorForFile:atFullPath
                                   pathIsRemote:YES
                                  failureReason:[self unsafeDescribeSFTPFailureWithSession:session sftp:NULL rc:statRC fallback:@"connection lost"]];
        return NO;
    }
    long long expectedSize = (statRC == 0 && (attrs.flags & LIBSSH2_SFTP_ATTR_SIZE)) ? (long long)attrs.filesize : -1;

    int f = open([localFile.path UTF8String], O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (f < 0) {
        [self unsafeCloseSFTPHandle:handle isDir:NO transportHealthy:YES];
        [self unsafeFileTransferSetErrorForFile:atFullPath pathIsRemote:NO failureReason:@"failed to open local file"];
        return NO;
    }

    NSDate *begin = [[NSDate alloc] init];
    NSDate *lastProgress = [[NSDate alloc] initWithTimeIntervalSince1970:0];

    long long recv_size = 0;
    char *buff = (char *)malloc(SFTP_BUFFER_SIZE);
    if (!buff) {
        close(f);
        [self unsafeCloseSFTPHandle:handle isDir:NO transportHealthy:YES];
        [self unsafeFileTransferSetErrorForFile:atFullPath pathIsRemote:YES failureReason:@"failed to allocate transfer buffer"];
        return NO;
    }
    BOOL readOK = YES;
    BOOL transportHealthy = YES;
    ssize_t lastRC = 0;
    NSTimeInterval stallTimeout = [self transferStallTimeout];
    date = [[NSDate alloc] initWithTimeIntervalSinceNow:stallTimeout];
    nsremoteshell_activity_begin();
    while (!self.destroyed) {
        if (continuationBlock && !continuationBlock()) { readOK = NO; transportHealthy = NO; break; }
        if (!self.isConnectedFileTransfer) { readOK = NO; transportHealthy = NO; break; }
        ssize_t n = libssh2_sftp_read(handle, buff, SFTP_BUFFER_SIZE);
        if (n < 0) {
            if (n == LIBSSH2_ERROR_EAGAIN) {
                if ([date timeIntervalSinceNow] < 0) {
                    lastRC = LIBSSH2_ERROR_TIMEOUT;
                    libssh2_session_set_last_error(session, LIBSSH2_ERROR_TIMEOUT, NULL);
                    readOK = NO;
                    transportHealthy = NO;
                    break;
                }
                NSRWaitForSessionSocket(session, self.associatedSocket, date, 50);
                continue;
            }
            lastRC = n;
            readOK = NO;
            transportHealthy = ![self isFatalTransportError:(long)n];
            break;
        }
        if (n == 0) {
            break;
        }
        ssize_t offset = 0;
        while (offset < n) {
            ssize_t written = write(f, buff + offset, (size_t)(n - offset));
            if (written < 0) {
                if (errno == EINTR) { continue; }
                readOK = NO;
                break;
            }
            offset += written;
        }
        if (!readOK) { break; }
        recv_size += n;
        date = [[NSDate alloc] initWithTimeIntervalSinceNow:stallTimeout];
        if (onProgress) {
            NSDate *now = [[NSDate alloc] init];
            if ([now timeIntervalSinceDate:lastProgress] > 0.1) {
                lastProgress = now;
                NSTimeInterval interval = [now timeIntervalSinceDate:begin];
                long long speed = interval > 0 ? (long long)(recv_size / interval) : 0;
                NSProgress *progress = [[NSProgress alloc] init];
                [progress setTotalUnitCount:expectedSize >= 0 ? expectedSize : recv_size];
                [progress setCompletedUnitCount:recv_size];
                dispatch_async(dispatch_get_main_queue(), ^{
                    onProgress(remoteFile.path, progress, speed);
                });
            }
        }
    }
    nsremoteshell_activity_end();
    free(buff);
    [self unsafeReadLastError];
    long long totalReported = expectedSize >= 0 ? expectedSize : recv_size;
    if (onProgress) {
        NSProgress *progress = [[NSProgress alloc] init];
        [progress setTotalUnitCount:totalReported];
        [progress setCompletedUnitCount:recv_size];
        NSTimeInterval interval = [[[NSDate alloc] init] timeIntervalSinceDate:begin];
        long long speed = interval > 0 ? (long long)(recv_size / interval) : 0;
        dispatch_async(dispatch_get_main_queue(), ^{
            onProgress(remoteFile.path, progress, speed);
        });
    }
    BOOL complete = readOK && (expectedSize < 0 || recv_size == expectedSize);
    if (!complete) {
        NSString *reason = lastRC < 0
            ? [self unsafeDescribeSFTPFailureWithSession:session
                                                    sftp:transportHealthy ? sftp : NULL
                                                      rc:(long)lastRC
                                                fallback:@"transport receive did not write full data"]
            : @"transport receive did not write full data";
        [self unsafeFileTransferSetErrorForFile:atFullPath
                                   pathIsRemote:YES
                                  failureReason:reason];
    }
    close(f);
    [self unsafeCloseSFTPHandle:handle isDir:NO transportHealthy:transportHealthy];
    return complete;
}

- (BOOL)unsafeDownloadRangeFromFile:(NSString*)atFullPath
                        toLocalPath:(NSString*)toFullPath
                             offset:(unsigned long long)offset
                             length:(unsigned long long)length
                         onProgress:(nullable void (^)(long long chunkBytesCompleted))onProgress
            withContinuationHandler:(nullable BOOL (^)(void))continuationBlock
{
    if (![self unsafeValidateSessionSFTP]) {
        [self unsafeFileTransferSetErrorForFile:atFullPath pathIsRemote:YES failureReason:@"broken connection"];
        return NO;
    }
    LIBSSH2_SESSION *session = self.associatedSession;
    LIBSSH2_SFTP *sftp = self.associatedFileTransfer;
    LIBSSH2_SFTP_HANDLE *handle = [self unsafeFileTransferOpenFileHandlerWithSession:session
                                                                            withSFTP:sftp
                                                                            withPath:atFullPath
                                                                            withFlag:LIBSSH2_FXF_READ
                                                                            withMode:0];
    if (!handle) {
        return NO;
    }
    if (offset > 0) {
        libssh2_sftp_seek64(handle, (libssh2_uint64_t)offset);
    }

    int f = open([toFullPath UTF8String], O_WRONLY | O_CREAT, 0644);
    if (f < 0) {
        [self unsafeCloseSFTPHandle:handle isDir:NO transportHealthy:YES];
        [self unsafeFileTransferSetErrorForFile:toFullPath pathIsRemote:NO failureReason:@"failed to open local file"];
        return NO;
    }

    char *buff = (char *)malloc(SFTP_BUFFER_SIZE);
    if (!buff) {
        close(f);
        [self unsafeCloseSFTPHandle:handle isDir:NO transportHealthy:YES];
        [self unsafeFileTransferSetErrorForFile:atFullPath pathIsRemote:YES failureReason:@"failed to allocate transfer buffer"];
        return NO;
    }

    unsigned long long recvSize = 0;
    BOOL readOK = YES;
    BOOL transportHealthy = YES;
    ssize_t lastRC = 0;
    NSTimeInterval stallTimeout = [self transferStallTimeout];
    NSDate *stallDate = [[NSDate alloc] initWithTimeIntervalSinceNow:stallTimeout];
    NSDate *lastProgress = [[NSDate alloc] initWithTimeIntervalSince1970:0];

    nsremoteshell_activity_begin();
    while (!self.destroyed && (length == 0 || recvSize < length)) {
        if (continuationBlock && !continuationBlock()) { readOK = NO; transportHealthy = NO; break; }
        if (!self.isConnectedFileTransfer) { readOK = NO; transportHealthy = NO; break; }

        size_t want = SFTP_BUFFER_SIZE;
        if (length > 0 && (length - recvSize) < want) {
            want = (size_t)(length - recvSize);
        }
        ssize_t n = libssh2_sftp_read(handle, buff, want);
        if (n < 0) {
            if (n == LIBSSH2_ERROR_EAGAIN) {
                if ([stallDate timeIntervalSinceNow] < 0) {
                    lastRC = LIBSSH2_ERROR_TIMEOUT;
                    libssh2_session_set_last_error(session, LIBSSH2_ERROR_TIMEOUT, NULL);
                    readOK = NO;
                    transportHealthy = NO;
                    break;
                }
                NSRWaitForSessionSocket(session, self.associatedSocket, stallDate, 50);
                continue;
            }
            lastRC = n;
            readOK = NO;
            transportHealthy = ![self isFatalTransportError:(long)n];
            break;
        }
        if (n == 0) {
            break;
        }
        ssize_t writtenOffset = 0;
        while (writtenOffset < n) {
            ssize_t w = pwrite(f,
                               buff + writtenOffset,
                               (size_t)(n - writtenOffset),
                               (off_t)(offset + recvSize + (unsigned long long)writtenOffset));
            if (w < 0) {
                if (errno == EINTR) { continue; }
                readOK = NO;
                break;
            }
            writtenOffset += w;
        }
        if (!readOK) { break; }
        recvSize += (unsigned long long)n;
        stallDate = [[NSDate alloc] initWithTimeIntervalSinceNow:stallTimeout];
        if (onProgress) {
            NSDate *now = [[NSDate alloc] init];
            if ([now timeIntervalSinceDate:lastProgress] > 0.1) {
                lastProgress = now;
                onProgress((long long)recvSize);
            }
        }
    }
    nsremoteshell_activity_end();

    free(buff);
    close(f);
    [self unsafeReadLastError];
    if (onProgress) {
        onProgress((long long)recvSize);
    }

    BOOL complete = readOK && (length == 0 || recvSize == length);
    if (!complete) {
        NSString *reason = lastRC < 0
            ? [self unsafeDescribeSFTPFailureWithSession:session
                                                    sftp:transportHealthy ? sftp : NULL
                                                      rc:(long)lastRC
                                                fallback:@"transport receive did not write full data"]
            : @"transport receive did not write full data";
        [self unsafeFileTransferSetErrorForFile:atFullPath
                                   pathIsRemote:YES
                                  failureReason:reason];
    }
    [self unsafeCloseSFTPHandle:handle isDir:NO transportHealthy:transportHealthy];
    return complete;
}

- (BOOL)unsafeDownloadChunksFromFile:(NSString *)atFullPath
                         toLocalPath:(NSString *)toFullPath
                           nextChunk:(BOOL (^)(unsigned long long *outOffset,
                                               unsigned long long *outLength,
                                               NSInteger *outIndex))nextChunk
                     onChunkProgress:(nullable void (^)(NSInteger chunkIndex, long long chunkBytesCompleted))onChunkProgress
                     onChunkComplete:(nullable void (^)(NSInteger chunkIndex))onChunkComplete
                         onChunkFail:(nullable BOOL (^)(NSInteger chunkIndex, NSString * _Nullable error))onChunkFail
             withContinuationHandler:(nullable BOOL (^)(void))continuationBlock
{
    if (!nextChunk) { return YES; }
    if (![self unsafeValidateSessionSFTP]) {
        [self unsafeFileTransferSetErrorForFile:atFullPath pathIsRemote:YES failureReason:@"broken connection"];
        return NO;
    }
    LIBSSH2_SESSION *session = self.associatedSession;
    LIBSSH2_SFTP *sftp = self.associatedFileTransfer;
    LIBSSH2_SFTP_HANDLE *handle = [self unsafeFileTransferOpenFileHandlerWithSession:session
                                                                            withSFTP:sftp
                                                                            withPath:atFullPath
                                                                            withFlag:LIBSSH2_FXF_READ
                                                                            withMode:0];
    if (!handle) {
        return NO;
    }

    int f = open([toFullPath UTF8String], O_WRONLY | O_CREAT, 0644);
    if (f < 0) {
        [self unsafeCloseSFTPHandle:handle isDir:NO transportHealthy:YES];
        [self unsafeFileTransferSetErrorForFile:toFullPath pathIsRemote:NO failureReason:@"failed to open local file"];
        return NO;
    }

    char *buff = (char *)malloc(SFTP_BUFFER_SIZE);
    if (!buff) {
        close(f);
        [self unsafeCloseSFTPHandle:handle isDir:NO transportHealthy:YES];
        [self unsafeFileTransferSetErrorForFile:atFullPath pathIsRemote:YES failureReason:@"failed to allocate transfer buffer"];
        return NO;
    }

    BOOL allOK = YES;
    BOOL transportHealthy = YES;
    unsigned long long currentHandleOffset = 0;
    NSTimeInterval stallTimeout = [self transferStallTimeout];

    nsremoteshell_activity_begin();
    while (!self.destroyed) {
        if (continuationBlock && !continuationBlock()) {
            allOK = NO;
            transportHealthy = NO;
            break;
        }
        if (!self.isConnectedFileTransfer) {
            allOK = NO;
            transportHealthy = NO;
            break;
        }

        unsigned long long offset = 0;
        unsigned long long length = 0;
        NSInteger chunkIndex = 0;
        if (!nextChunk(&offset, &length, &chunkIndex)) {
            break;
        }

        // Skip seek when the next chunk continues immediately where the last
        // one ended so libssh2's read-ahead pipeline stays warm.
        if (offset != currentHandleOffset) {
            libssh2_sftp_seek64(handle, (libssh2_uint64_t)offset);
            currentHandleOffset = offset;
        }

        unsigned long long recvSize = 0;
        BOOL readOK = YES;
        ssize_t lastRC = 0;
        NSDate *stallDate = [[NSDate alloc] initWithTimeIntervalSinceNow:stallTimeout];
        NSDate *lastProgress = [[NSDate alloc] initWithTimeIntervalSince1970:0];

        while (!self.destroyed && (length == 0 || recvSize < length)) {
            if (continuationBlock && !continuationBlock()) { readOK = NO; transportHealthy = NO; break; }
            if (!self.isConnectedFileTransfer) { readOK = NO; transportHealthy = NO; break; }

            size_t want = SFTP_BUFFER_SIZE;
            if (length > 0 && (length - recvSize) < want) {
                want = (size_t)(length - recvSize);
            }
            ssize_t n = libssh2_sftp_read(handle, buff, want);
            if (n < 0) {
                if (n == LIBSSH2_ERROR_EAGAIN) {
                    if ([stallDate timeIntervalSinceNow] < 0) {
                        lastRC = LIBSSH2_ERROR_TIMEOUT;
                        libssh2_session_set_last_error(session, LIBSSH2_ERROR_TIMEOUT, NULL);
                        readOK = NO;
                        transportHealthy = NO;
                        break;
                    }
                    NSRWaitForSessionSocket(session, self.associatedSocket, stallDate, 50);
                    continue;
                }
                lastRC = n;
                readOK = NO;
                transportHealthy = ![self isFatalTransportError:(long)n];
                break;
            }
            if (n == 0) {
                break;
            }
            ssize_t writtenOffset = 0;
            while (writtenOffset < n) {
                ssize_t w = pwrite(f,
                                   buff + writtenOffset,
                                   (size_t)(n - writtenOffset),
                                   (off_t)(offset + recvSize + (unsigned long long)writtenOffset));
                if (w < 0) {
                    if (errno == EINTR) { continue; }
                    readOK = NO;
                    break;
                }
                writtenOffset += w;
            }
            if (!readOK) { break; }
            recvSize += (unsigned long long)n;
            currentHandleOffset += (unsigned long long)n;
            stallDate = [[NSDate alloc] initWithTimeIntervalSinceNow:stallTimeout];
            if (onChunkProgress) {
                NSDate *now = [[NSDate alloc] init];
                if ([now timeIntervalSinceDate:lastProgress] > 0.1) {
                    lastProgress = now;
                    onChunkProgress(chunkIndex, (long long)recvSize);
                }
            }
        }

        if (onChunkProgress) {
            onChunkProgress(chunkIndex, (long long)recvSize);
        }

        BOOL complete = readOK && (length == 0 || recvSize == length);
        if (complete) {
            if (onChunkComplete) {
                onChunkComplete(chunkIndex);
            }
        } else {
            NSString *reason = lastRC < 0
                ? [self unsafeDescribeSFTPFailureWithSession:session
                                                        sftp:transportHealthy ? sftp : NULL
                                                          rc:(long)lastRC
                                                    fallback:@"transport receive did not write full data"]
                : @"transport receive did not write full data";
            [self unsafeFileTransferSetErrorForFile:atFullPath pathIsRemote:YES failureReason:reason];
            BOOL shouldContinue = NO;
            if (onChunkFail) {
                shouldContinue = onChunkFail(chunkIndex, reason);
            }
            if (!transportHealthy || !shouldContinue) {
                allOK = NO;
                break;
            }
            // Force a fresh seek on the next chunk after a partial/failed read.
            currentHandleOffset = ULLONG_MAX;
        }
    }
    nsremoteshell_activity_end();

    free(buff);
    close(f);
    [self unsafeReadLastError];
    [self unsafeCloseSFTPHandle:handle isDir:NO transportHealthy:transportHealthy];
    return allOK;
}

- (BOOL)unsafeDownloadRecursiveAtPath:(NSString*)atPath
                          toLocalPath:(NSString*)toPath
                           onProgress:(NSRemoteFileTransferProgressBlock)onProgress
              withContinuationHandler:(BOOL (^)(void))continuationBlock
                                depth:(int)depth
{
    return [self unsafeDownloadRecursiveAtPath:atPath
                                     knownFile:nil
                                   toLocalPath:toPath
                                    onProgress:onProgress
                       withContinuationHandler:continuationBlock
                                         depth:depth];
}

- (BOOL)unsafeDownloadRecursiveAtPath:(NSString*)atPath
                            knownFile:(nullable NSRemoteFile *)knownFile
                          toLocalPath:(NSString*)toPath // target path, full path or inherit name from target
                           onProgress:(NSRemoteFileTransferProgressBlock)onProgress
              withContinuationHandler:(BOOL (^)(void))continuationBlock
                                depth:(int)depth
{
    @autoreleasepool {
        if (depth > SFTP_RECURSIVE_DEPTH) {
            [self unsafeFileTransferSetErrorForFile:atPath pathIsRemote:YES failureReason:@"too many items inside dir"];
            return NO;
        }
        if (continuationBlock && !continuationBlock()) {
            [self unsafeFileTransferSetErrorForFile:atPath pathIsRemote:YES failureReason:@"user canceled"];
            return NO;
        }
        
        atPath = [atPath stringByExpandingTildeInPath];
        
        NSURL *remoteFile = [[NSURL alloc] initFileURLWithPath:atPath];
        NSURL *localFile = [[NSURL alloc] initFileURLWithPath:toPath];
        
        // inherit filename from remote file path
        if ([toPath hasSuffix:@"/"]) {
            localFile = [localFile URLByAppendingPathComponent:atPath.lastPathComponent];
        }
        
        // now make sure the dir exists
        do {
            NSURL *dir = [localFile URLByDeletingLastPathComponent];
            [NSFileManager.defaultManager createDirectoryAtURL:dir
                                   withIntermediateDirectories:YES
                                                    attributes:NULL
                                                         error:NULL];
            BOOL isDir;
            BOOL exists = [NSFileManager.defaultManager fileExistsAtPath:dir.path
                                                             isDirectory:&isDir];
            if (!exists || !isDir) {
                [self unsafeFileTransferSetErrorForFile:dir.path pathIsRemote:NO failureReason:@"permission denied"];
                return NO;
            }
        } while (false);
        
        // Reuse readdir metadata for non-symlinks to skip per-entry stat RTTs.
        NSRemoteFile *file = (knownFile && !knownFile.isLink) ? knownFile : [self unsafeGetFileInfo:atPath];
        if (![self unsafeValidateSessionSFTP]) { return NO; }
        if (file && file.isDirectory) {
            NSArray<NSRemoteFile*> *array = [self unsafeGetDirFileListAt:atPath];
            if (!array) {
                [self unsafeFileTransferSetErrorForFile:atPath pathIsRemote:YES failureReason:@"failed to retrieve information"];
                return NO;
            }
            // now because it is a directory, we create one on our local path
            NSURL *localBase = localFile; // don't remove this, it will make code cleaner
            // TODO: Copy All File Attribute
//            NSRLog(@"creating dir %@ to %@", remoteFile.path, localBase.path);
            [NSFileManager.defaultManager createDirectoryAtURL:localBase
                                   withIntermediateDirectories:YES
                                                    attributes:NULL
                                                         error:NULL];
            BOOL isDir = NO;
            BOOL exists = [NSFileManager.defaultManager fileExistsAtPath:localBase.path isDirectory:&isDir];
            if (!exists || !isDir) {
                [self unsafeFileTransferSetErrorForFile:localBase.path pathIsRemote:NO failureReason:@"permission denied"];
                return NO;
            }
            NSURL *base = [[NSURL alloc] initFileURLWithPath:atPath];
            for (NSRemoteFile *child in array) {
                NSURL *targetPath = [base URLByAppendingPathComponent:child.name];
                NSURL *localTargetPath = [localBase URLByAppendingPathComponent:child.name];
                int ret = [self unsafeDownloadRecursiveAtPath:targetPath.path
                                                    knownFile:child
                                                  toLocalPath:localTargetPath.path
                                                   onProgress:onProgress
                                      withContinuationHandler:continuationBlock
                                                        depth:depth + 1];
                if (!ret) { return NO; }
            }
            return YES;
        } else {
            // treat anything else as regular file or we will handle error later on
            // now because it is a "regular" file, overwrite requires to remove it
            BOOL exists = [[NSFileManager defaultManager] fileExistsAtPath:localFile.path];
            if (exists) {
                NSError *error = NULL;
                [NSFileManager.defaultManager removeItemAtURL:localFile error:&error];
                if (error) {
                    [self unsafeFileTransferSetErrorForFile:localFile.path pathIsRemote:NO failureReason:@"permission denied"];
                    return NO;
                }
            }
            return [self unsafeDownloadFromFileAndWait:remoteFile.path
                                           toLocalPath:localFile.path
                                            onProgress:onProgress
                               withContinuationHandler:continuationBlock];
        }
    }
}

- (BOOL)unsafeSetPermissions:(unsigned long)mode atPath:(NSString *)atPath {
    if (![atPath hasPrefix:@"/"] || atPath.length < 2) {
        [self unsafeFileTransferSetErrorForFile:atPath pathIsRemote:YES failureReason:@"invalid parameter"];
        return NO;
    }
    if (![self unsafeValidateSessionSFTP]) {
        [self unsafeFileTransferSetErrorForFile:atPath pathIsRemote:YES failureReason:@"connection broken"];
        return NO;
    }
    LIBSSH2_SESSION *session = self.associatedSession;
    LIBSSH2_SFTP *sftp = self.associatedFileTransfer;
    LIBSSH2_SFTP_ATTRIBUTES attrs;
    memset(&attrs, 0, sizeof(attrs));
    attrs.flags = LIBSSH2_SFTP_ATTR_PERMISSIONS;
    attrs.permissions = mode & 07777;

    NSDate *date = [[NSDate alloc] initWithTimeIntervalSinceNow:MAX([self.operationTimeout doubleValue], 1.0)];
    int rc = -1;
    const char *path = [atPath UTF8String];
    unsigned int pathLen = (unsigned int)strlen(path);
    while (!self.destroyed) {
        if ([date timeIntervalSinceNow] < 0) {
            rc = LIBSSH2_ERROR_TIMEOUT;
            libssh2_session_set_last_error(session, LIBSSH2_ERROR_TIMEOUT, NULL);
            break;
        }
        rc = libssh2_sftp_stat_ex(sftp, path, pathLen, LIBSSH2_SFTP_SETSTAT, &attrs);
        if (rc == LIBSSH2_ERROR_EAGAIN) {
            NSRWaitForSessionSocket(session, self.associatedSocket, date, 50);
            continue;
        }
        break;
    }
    [self unsafeReadLastError];
    if (rc != 0) {
        NSString *reason = [self unsafeDescribeSFTPFailureWithSession:session
                                                                 sftp:sftp
                                                                   rc:rc
                                                             fallback:@"failed to set permissions"];
        [self unsafeFileTransferSetErrorForFile:atPath pathIsRemote:YES failureReason:reason];
        if ([self isFatalTransportError:rc]) {
            [self unsafeDisconnect];
        }
        return NO;
    }
    return YES;
}

- (BOOL)unsafeRenameFileAndWait:(NSString *)atPath
                    withNewPath:(NSString *)newPath
{
    if (![atPath hasPrefix:@"/"] || atPath.length < 1 || ![newPath hasPrefix:@"/"] || newPath.length < 1) {
        [self unsafeFileTransferSetErrorForFile:atPath pathIsRemote:YES failureReason:@"invalid parameter"];
        return NO;
    }
    
#if DEBUG
    assert(atPath.length > 1);
    assert(newPath.length > 1);
#endif
    
    if (![self unsafeValidateSessionSFTP]) {
        [self unsafeFileTransferSetErrorForFile:atPath pathIsRemote:YES failureReason:@"connection broken"];
        return NO;
    }
    LIBSSH2_SESSION *session = self.associatedSession;
    LIBSSH2_SFTP *sftp = self.associatedFileTransfer;
//    NSRLog(@"rename %@ to %@", atPath, newPath);
    
    NSDate *date = [[NSDate alloc] initWithTimeIntervalSinceNow:MAX([self.operationTimeout doubleValue], 1.0)];
    long long rc = 0;
    while (!self.destroyed) {
        if ([date timeIntervalSinceNow] < 0) {
            rc = LIBSSH2_ERROR_TIMEOUT;
            libssh2_session_set_last_error(session, LIBSSH2_ERROR_TIMEOUT, NULL);
            break;
        }
        int mode = 0
        | LIBSSH2_SFTP_RENAME_OVERWRITE
        | LIBSSH2_SFTP_RENAME_ATOMIC
        | LIBSSH2_SFTP_RENAME_NATIVE;
        const char *acp = [atPath UTF8String];
        const char *ncp = [newPath UTF8String];
        rc = libssh2_sftp_rename_ex(sftp,
                                    acp,
                                    (unsigned int)strlen(acp),
                                    newPath.UTF8String,
                                    (unsigned int)strlen(ncp),
                                    mode);
        if (rc == LIBSSH2_ERROR_EAGAIN) {
            NSRWaitForSessionSocket(session, self.associatedSocket, date, 50);
            continue;
        }
        break;
    }
    [self unsafeReadLastError];
    if (rc != 0) {
        NSString *reason = [self unsafeDescribeSFTPFailureWithSession:session
                                                                 sftp:sftp
                                                                   rc:(long)rc
                                                             fallback:@"remote permission denied"];
        [self unsafeFileTransferSetErrorForFile:atPath pathIsRemote:YES failureReason:reason];
        if ([self isFatalTransportError:(long)rc]) {
            [self unsafeDisconnect];
        }
        return NO;
    }
    return YES;
}

- (void)unsafeFileTransferSetErrorForFile:(NSString*)filePath
                             pathIsRemote:(BOOL)pathIsRemote
                            failureReason:(NSString*)failureReason
{
    NSString *description = [[NSString alloc] initWithFormat:@"%@ raising error %@ with file at path %@",
                             pathIsRemote ? @"remote" : @"local",
                             failureReason,
                             filePath];
    NSRLog(@"%@", description);
    @synchronized (self) {
        self.lastFileTransferError = description;
    }
}

@end
