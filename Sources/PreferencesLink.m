#import "PreferencesLink.h"
#include <errno.h>
#include <fcntl.h>
#include <sys/socket.h>
#include <unistd.h>

typedef struct {
    PreferencesMessageType type;
    int32_t value;
} PreferencesMessage;

@implementation PreferencesLink {
    int _socket;
    dispatch_source_t _reader;
    void (^_receive)(PreferencesMessageType, int32_t);
    dispatch_block_t _closed;
    PreferencesMessage _incoming;
    size_t _received;
}

- (instancetype)initWithSocket:(int)socket
                       receive:(void (^)(PreferencesMessageType, int32_t))receive
                        closed:(dispatch_block_t)closed {
    self = [super init];
    if (!self) {
        close(socket);
        return nil;
    }
    int enabled = 1;
    if (fcntl(socket, F_SETFD, FD_CLOEXEC) < 0 ||
        setsockopt(socket, SOL_SOCKET, SO_NOSIGPIPE, &enabled, sizeof(enabled)) < 0) {
        close(socket);
        return nil;
    }
    _socket = socket;
    _receive = [receive copy];
    _closed = [closed copy];
    _reader = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)socket, 0,
                                     dispatch_get_main_queue());
    __weak PreferencesLink *link = self;
    dispatch_source_set_event_handler(_reader, ^{ [link readMessages]; });
    dispatch_source_set_cancel_handler(_reader, ^{ close(socket); });
    dispatch_activate(_reader);
    return self;
}

- (void)dealloc {
    if (_reader) {
        dispatch_source_cancel(_reader);
    }
}

- (void)disconnect {
    if (_reader) {
        dispatch_source_cancel(_reader);
        _reader = nil;
        _closed();
    }
}

- (void)readMessages {
    while (_reader) {
        char *bytes = (char *)&_incoming;
        ssize_t count = recv(_socket, bytes + _received, sizeof(_incoming) - _received, MSG_DONTWAIT);
        if (count > 0) {
            _received += (size_t)count;
            if (_received == sizeof(_incoming)) {
                _received = 0;
                _receive(_incoming.type, _incoming.value);
            }
        } else if (count < 0 && errno == EINTR) {
            continue;
        } else {
            if (count == 0 || (errno != EAGAIN && errno != EWOULDBLOCK)) {
                [self disconnect];
            }
            return;
        }
    }
}

- (BOOL)send:(PreferencesMessageType)type value:(int32_t)value {
    PreferencesMessage message = {type, value};
    const char *bytes = (const char *)&message;
    size_t sent = 0;
    while (_reader && sent < sizeof(message)) {
        ssize_t count = send(_socket, bytes + sent, sizeof(message) - sent, MSG_DONTWAIT);
        if (count > 0) {
            sent += (size_t)count;
        } else if (count == 0 || errno != EINTR) {
            [self disconnect];
            return NO;
        }
    }
    return sent == sizeof(message);
}
@end
