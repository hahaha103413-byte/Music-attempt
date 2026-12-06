#import "YTMSpineRuntime.h"
#import "../Headers/Localization.h"
#import <WebKit/WebKit.h>

static NSString *YTMSpineNetworkError(NSError *error) {
    if ([error.domain isEqualToString:NSURLErrorDomain]) {
        switch (error.code) {
            case NSURLErrorNotConnectedToInternet: return @"The device is offline.";
            case NSURLErrorTimedOut: return @"The module server took too long to respond.";
            case NSURLErrorCannotFindHost:
            case NSURLErrorDNSLookupFailed: return @"The module server's address could not be found.";
            case NSURLErrorCannotConnectToHost: return @"Could not connect to the module server.";
            case NSURLErrorNetworkConnectionLost: return @"The connection to the module server was lost.";
            case NSURLErrorSecureConnectionFailed:
            case NSURLErrorServerCertificateHasBadDate:
            case NSURLErrorServerCertificateUntrusted:
            case NSURLErrorServerCertificateHasUnknownRoot:
            case NSURLErrorServerCertificateNotYetValid: return @"The secure connection to the module server failed.";
        }
    }
    return @"A module network request failed.";
}

@interface YTMSpineRuntime () <WKScriptMessageHandler, WKNavigationDelegate, NSURLSessionDataDelegate>
@property (nonatomic, strong) WKWebView *web;
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSMutableDictionary *> *requests;
@property (nonatomic, strong) NSDictionary *command;
@property (nonatomic, copy) void (^result)(id value, NSString *error);
@property (nonatomic) BOOL started;
@property (nonatomic) NSUInteger requestCount;
@end

@implementation YTMSpineRuntime

- (void)runInView:(UIView *)parent source:(NSString *)source action:(NSString *)action
         argument:(id)argument settings:(NSDictionary *)settings
       completion:(void (^)(id value, NSString *error))completion {
    NSURL *url = [NSBundle.mainBundle URLForResource:@"runner" withExtension:@"html"];
#if !defined(MUSIC_ATTEMPT_STANDALONE)
    if (!url) url = [NSBundle.ytmu_defaultBundle URLForResource:@"runner" withExtension:@"html"];
#endif
    NSString *html = url ? [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:nil] : nil;
    if (!html.length) {
        dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, @"The module runtime resource is missing."); });
        return;
    }

    self.result = completion;
    self.command = @{@"source": source, @"action": action, @"argument": argument ?: NSNull.null, @"values": settings ?: @{}};
    self.requests = [NSMutableDictionary dictionary];
    NSURLSessionConfiguration *network = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    network.HTTPCookieStorage = nil;
    network.HTTPShouldSetCookies = NO;
    network.URLCredentialStorage = nil;
    network.timeoutIntervalForRequest = 15;
    network.timeoutIntervalForResource = 25;
    self.session = [NSURLSession sessionWithConfiguration:network delegate:self delegateQueue:NSOperationQueue.mainQueue];

    WKWebViewConfiguration *configuration = [[WKWebViewConfiguration alloc] init];
    configuration.websiteDataStore = WKWebsiteDataStore.nonPersistentDataStore;
    [configuration.userContentController addScriptMessageHandler:self name:@"moduleRunner"];
    self.web = [[WKWebView alloc] initWithFrame:CGRectMake(0, 0, 1, 1) configuration:configuration];
    self.web.alpha = 0.01;
    self.web.userInteractionEnabled = NO;
    self.web.accessibilityElementsHidden = YES;
    self.web.navigationDelegate = self;
    [parent addSubview:self.web];
    [self.web loadHTMLString:html baseURL:nil];

    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 180 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        [weakSelf finish:nil error:@"The module operation timed out."];
    });
}

- (void)webView:(WKWebView *)webView decidePolicyForNavigationAction:(WKNavigationAction *)action
 decisionHandler:(void (^)(WKNavigationActionPolicy))decision {
    decision([action.request.URL.scheme isEqualToString:@"about"] ? WKNavigationActionPolicyAllow : WKNavigationActionPolicyCancel);
}

- (void)webViewWebContentProcessDidTerminate:(WKWebView *)webView {
    [self finish:nil error:@"The module renderer stopped."];
}

- (void)send:(NSDictionary *)payload function:(NSString *)function {
    NSData *data = [NSJSONSerialization dataWithJSONObject:payload options:0 error:nil];
    if (!data) return;
    NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    [self.web evaluateJavaScript:[NSString stringWithFormat:@"%@(%@)", function, json] completionHandler:nil];
}

- (void)userContentController:(WKUserContentController *)controller didReceiveScriptMessage:(WKScriptMessage *)message {
    if (!message.frameInfo.isMainFrame || ![message.body isKindOfClass:NSDictionary.class] || !self.result) return;
    NSDictionary *body = message.body;
    NSString *kind = body[@"kind"];
    if ([kind isEqual:@"ready"] && !self.started) {
        self.started = YES;
        [self send:self.command function:@"window.musicAttemptStart"];
    } else if (self.started && [kind isEqual:@"done"]) {
        NSString *error = [body[@"error"] isKindOfClass:NSString.class] ? body[@"error"] : nil;
        [self finish:body[@"value"] error:error];
    } else if (self.started && [kind isEqual:@"fetch"]) {
        if (++self.requestCount > 128) {
            [self finish:nil error:@"The module made too many requests."];
        } else {
            [self fetch:body];
        }
    }
}

- (void)fetch:(NSDictionary *)body {
    NSNumber *identifier = [body[@"id"] isKindOfClass:NSNumber.class] ? body[@"id"] : @0;
    NSString *raw = [body[@"url"] isKindOfClass:NSString.class] ? body[@"url"] : @"";
    NSURL *url = raw.length <= 4096 ? [NSURL URLWithString:raw] : nil;
    NSString *method = [body[@"method"] isKindOfClass:NSString.class] ? [body[@"method"] uppercaseString] : @"GET";
    NSString *encoded = [body[@"body"] isKindOfClass:NSString.class] ? body[@"body"] : nil;
    NSData *data = encoded && encoded.length <= 349528 ? [[NSData alloc] initWithBase64EncodedString:encoded options:0] : nil;
    if (![url.scheme.lowercaseString isEqualToString:@"https"] || !url.host.length || url.user || url.password ||
        ![@[@"GET", @"HEAD", @"POST", @"PUT", @"DELETE", @"PATCH"] containsObject:method] || (encoded && !data) || data.length > 262144) {
        [self send:@{@"kind": @"response", @"id": identifier, @"error": @"The module sent an invalid HTTPS request."}
           function:@"window.musicAttemptResponse"];
        return;
    }

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = method;
    if (![method isEqualToString:@"GET"] && ![method isEqualToString:@"HEAD"]) request.HTTPBody = data;
    NSDictionary *headers = [body[@"headers"] isKindOfClass:NSDictionary.class] ? body[@"headers"] : @{};
    NSCharacterSet *forbidden = NSCharacterSet.controlCharacterSet;
    for (NSString *name in headers) {
        NSString *value = headers[name];
        if (![value isKindOfClass:NSString.class] || name.length > 75 || value.length > 8192 ||
            [name rangeOfCharacterFromSet:forbidden].location != NSNotFound ||
            [value rangeOfCharacterFromSet:forbidden].location != NSNotFound ||
            [@[@"host", @"cookie", @"content-length", @"transfer-encoding", @"connection"] containsObject:name.lowercaseString]) continue;
        [request setValue:value forHTTPHeaderField:name];
    }
    NSURLSessionDataTask *task = [self.session dataTaskWithRequest:request];
    self.requests[@(task.taskIdentifier)] = [@{@"id": identifier, @"data": [NSMutableData data]} mutableCopy];
    [task resume];
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
 willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
 completionHandler:(void (^)(NSURLRequest *))completionHandler {
    // The shared module bridge checks each redirect before issuing the next request.
    completionHandler(nil);
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveResponse:(NSURLResponse *)response
 completionHandler:(void (^)(NSURLSessionResponseDisposition))completion {
    NSHTTPURLResponse *http = [response isKindOfClass:NSHTTPURLResponse.class] ? (id)response : nil;
    BOOL redirect = [@[@301, @302, @303, @307, @308] containsObject:@(http.statusCode)] &&
        [http valueForHTTPHeaderField:@"Location"].length;
    if (http && (redirect || [task.originalRequest.HTTPMethod isEqualToString:@"HEAD"])) {
        // The bridge only needs the headers for a redirect or a HEAD response.
        self.requests[@(task.taskIdentifier)][@"headerResponse"] = http;
        completion(NSURLSessionResponseCancel);
    } else if (response.expectedContentLength > 2 * 1024 * 1024) {
        self.requests[@(task.taskIdentifier)][@"tooLarge"] = @YES;
        completion(NSURLSessionResponseCancel);
    } else {
        completion(NSURLSessionResponseAllow);
    }
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    NSMutableDictionary *item = self.requests[@(task.taskIdentifier)];
    NSMutableData *bytes = item[@"data"];
    if (bytes.length + data.length > 2 * 1024 * 1024) {
        item[@"tooLarge"] = @YES;
        [task cancel];
    } else {
        [bytes appendData:data];
    }
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    NSDictionary *item = self.requests[@(task.taskIdentifier)];
    [self.requests removeObjectForKey:@(task.taskIdentifier)];
    if (!item || !self.result) return;
    NSHTTPURLResponse *headerResponse = item[@"headerResponse"];
    NSHTTPURLResponse *response = headerResponse ?: ([task.response isKindOfClass:NSHTTPURLResponse.class] ? (id)task.response : nil);
    if (!response || (error && !headerResponse)) {
        NSString *failure = [item[@"tooLarge"] boolValue] ? @"The module server response was too large." : YTMSpineNetworkError(error);
        [self send:@{@"kind": @"response", @"id": item[@"id"], @"error": failure}
           function:@"window.musicAttemptResponse"];
    } else {
        NSString *encoded = [item[@"data"] base64EncodedStringWithOptions:0];
        NSString *contentType = [response valueForHTTPHeaderField:@"Content-Type"] ?: response.MIMEType ?: @"text/plain";
        NSMutableDictionary *headers = [@{@"content-type": contentType} mutableCopy];
        NSString *location = [response valueForHTTPHeaderField:@"Location"];
        if (location.length) headers[@"location"] = location;
        [self send:@{@"kind": @"response", @"id": item[@"id"], @"status": @(response.statusCode),
                     @"bodyBase64": encoded, @"headers": headers}
           function:@"window.musicAttemptResponse"];
    }
}

- (void)finish:(id)value error:(NSString *)error {
    void (^completion)(id, NSString *) = self.result;
    if (!completion) return;
    [self cancel];
    completion(value, error);
}

- (void)cancel {
    self.result = nil;
    [self.session invalidateAndCancel];
    self.session = nil;
    [self.requests removeAllObjects];
    [self.web stopLoading];
    [self.web.configuration.userContentController removeScriptMessageHandlerForName:@"moduleRunner"];
    [self.web removeFromSuperview];
    self.web = nil;
}

@end
