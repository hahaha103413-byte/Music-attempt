#import "YTMSpineRuntime.h"
#import "../Headers/Localization.h"
#import <WebKit/WebKit.h>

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
    NSData *data = [body[@"body"] isKindOfClass:NSString.class] ? [body[@"body"] dataUsingEncoding:NSUTF8StringEncoding] : nil;
    if (![url.scheme.lowercaseString isEqualToString:@"https"] || !url.host.length || url.user || url.password ||
        ![@[@"GET", @"HEAD", @"POST", @"PUT", @"DELETE", @"PATCH"] containsObject:method] || data.length > 262144) {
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
    // Return the redirect response. Never forward a module's credentials to another URL.
    completionHandler(nil);
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveResponse:(NSURLResponse *)response
 completionHandler:(void (^)(NSURLSessionResponseDisposition))completion {
    completion(response.expectedContentLength > 2 * 1024 * 1024 ? NSURLSessionResponseCancel : NSURLSessionResponseAllow);
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    NSMutableData *bytes = self.requests[@(task.taskIdentifier)][@"data"];
    if (bytes.length + data.length > 2 * 1024 * 1024) [task cancel];
    else [bytes appendData:data];
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    NSDictionary *item = self.requests[@(task.taskIdentifier)];
    [self.requests removeObjectForKey:@(task.taskIdentifier)];
    if (!item || !self.result) return;
    NSHTTPURLResponse *response = [task.response isKindOfClass:NSHTTPURLResponse.class] ? (id)task.response : nil;
    if (error || !response) {
        [self send:@{@"kind": @"response", @"id": item[@"id"], @"error": @"A module network request failed."}
           function:@"window.musicAttemptResponse"];
    } else {
        NSString *text = [[NSString alloc] initWithData:item[@"data"] encoding:NSUTF8StringEncoding] ?: @"";
        NSString *type = response.MIMEType ?: @"text/plain";
        [self send:@{@"kind": @"response", @"id": item[@"id"], @"status": @(response.statusCode),
                     @"body": text, @"headers": @{@"content-type": type}}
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
