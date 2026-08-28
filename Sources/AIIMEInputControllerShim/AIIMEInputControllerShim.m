#import "AIIMEInputControllerShim.h"

#import <AppKit/AppKit.h>
#import <InputMethodKit/InputMethodKit.h>
#import <os/log.h>

@protocol AIIMEInputSessionHandling <NSObject>

- (void)aiimeActivateWithClient:(nullable id)client;
- (void)aiimeDeactivateWithClient:(nullable id)client;
- (void)aiimeCommitWithClient:(nullable id)client;
- (NSUInteger)aiimeRecognizedEventsForClient:(nullable id)client;
- (BOOL)aiimeHandleEvent:(nullable NSEvent *)event client:(nullable id)client;
- (BOOL)aiimeInputText:(nullable NSString *)text client:(nullable id)client;
- (BOOL)aiimeInputText:(nullable NSString *)text
                   key:(NSInteger)keyCode
             modifiers:(NSUInteger)flags
                client:(nullable id)client;
- (BOOL)aiimeCommandNamed:(NSString *)selectorName
                   client:(nullable id)client;
- (NSMenu *)aiimeMenuForClient:(nullable id)client;
- (void)aiimeShowPreferencesWithClient:(nullable id)client;
- (void)aiimeOpenUserDataDirectoryWithClient:(nullable id)client;
- (void)aiimeHidePalettes;
- (NSArray<NSString *> *)aiimeDiagnosticCandidatePresentation;

@end

static os_log_t AIIMEControllerLog(void) {
  static os_log_t log;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    log = os_log_create("com.bluuemp.inputmethod.aiime", "ObjCController");
  });
  return log;
}

@interface AIIMEInputController : IMKInputController {
 @private
  id<AIIMEInputSessionHandling> _inputSession;
}
@end

@implementation AIIMEInputController

- (instancetype)initWithServer:(IMKServer *)server
                       delegate:(id)delegate
                         client:(id)inputClient {
  self = [super initWithServer:server delegate:delegate client:inputClient];
  if (self) {
    Class sessionClass = NSClassFromString(@"AIIMEInputSession");
    if (sessionClass == Nil) {
      os_log_fault(AIIMEControllerLog(),
                   "Swift input session class is unavailable");
      [self release];
      return nil;
    }

    _inputSession = [[sessionClass alloc] init];
    if (_inputSession == nil) {
      os_log_fault(AIIMEControllerLog(),
                   "Swift input session could not be initialized");
      [self release];
      return nil;
    }

    os_log_info(AIIMEControllerLog(),
                "Objective-C input controller initialized");
  }
  return self;
}

- (void)dealloc {
  [_inputSession release];
  _inputSession = nil;
  [super dealloc];
}

- (id)effectiveClient:(id)sender {
  return sender != nil ? sender : [self client];
}

- (void)activateServer:(id)sender {
  [super activateServer:sender];
  [_inputSession aiimeActivateWithClient:[self effectiveClient:sender]];
}

- (void)deactivateServer:(id)sender {
  [_inputSession aiimeDeactivateWithClient:[self effectiveClient:sender]];
  [super deactivateServer:sender];
}

- (void)commitComposition:(id)sender {
  [_inputSession aiimeCommitWithClient:[self effectiveClient:sender]];
  [super commitComposition:sender];
}

- (NSUInteger)recognizedEvents:(id)sender {
  if (_inputSession == nil) {
    return NSEventMaskKeyDown;
  }
  return [_inputSession
      aiimeRecognizedEventsForClient:[self effectiveClient:sender]];
}

- (BOOL)handleEvent:(NSEvent *)event client:(id)sender {
  return [_inputSession aiimeHandleEvent:event
                                   client:[self effectiveClient:sender]];
}

- (BOOL)inputText:(NSString *)text client:(id)sender {
  // Some clients choose the key-binding callback instead of handleEvent:.
  // Preserve the live modifiers so standard editing shortcuts still return
  // NO from the Swift session and continue down the client's responder chain.
  NSUInteger flags = [NSEvent modifierFlags] &
      NSEventModifierFlagDeviceIndependentFlagsMask;
  return [_inputSession aiimeInputText:text
                                   key:0
                             modifiers:flags
                                client:[self effectiveClient:sender]];
}

- (BOOL)inputText:(NSString *)text
              key:(NSInteger)keyCode
        modifiers:(NSUInteger)flags
           client:(id)sender {
  return [_inputSession aiimeInputText:text
                                   key:keyCode
                             modifiers:flags
                                client:[self effectiveClient:sender]];
}

- (BOOL)didCommandBySelector:(SEL)selector client:(id)sender {
  return [_inputSession aiimeCommandNamed:NSStringFromSelector(selector)
                                   client:[self effectiveClient:sender]];
}

- (NSMenu *)menu {
  NSMenu *menu = [_inputSession
      aiimeMenuForClient:[self effectiveClient:nil]];
  return menu != nil ? menu : [super menu];
}

- (void)showPreferences:(id)sender {
  [_inputSession
      aiimeShowPreferencesWithClient:[self effectiveClient:sender]];
}

- (void)openUserDataDirectory:(id)sender {
  [_inputSession
      aiimeOpenUserDataDirectoryWithClient:[self effectiveClient:sender]];
}

- (void)hidePalettes {
  // InputMethodKit calls this while switching clients or applications. Its
  // default implementation can hide every window owned by the input method;
  // AIIME only treats the candidate panel as a palette, not Settings.
  [_inputSession aiimeHidePalettes];
}

@end

Class AIIMEInputControllerClass(void) {
  return [AIIMEInputController class];
}

@interface AIIMEDiagnosticTextClient : NSObject <IMKTextInput> {
 @private
  NSString *_markedText;
  NSString *_insertedText;
}

@property(nonatomic, readonly) NSString *markedText;
@property(nonatomic, readonly) NSString *insertedText;

@end


@implementation AIIMEDiagnosticTextClient

- (instancetype)init {
  self = [super init];
  if (self) {
    _markedText = [@"" copy];
    _insertedText = [@"" copy];
  }
  return self;
}

- (void)dealloc {
  [_markedText release];
  [_insertedText release];
  [super dealloc];
}

- (NSString *)markedText {
  return _markedText;
}

- (NSString *)insertedText {
  return _insertedText;
}

- (void)insertText:(id)string replacementRange:(NSRange)replacementRange {
  (void)replacementRange;
  NSString *value = [string isKindOfClass:[NSString class]]
      ? (NSString *)string
      : [string description];
  [_insertedText release];
  _insertedText = [value copy];
}

- (void)setMarkedText:(id)string
        selectionRange:(NSRange)selectionRange
      replacementRange:(NSRange)replacementRange {
  (void)selectionRange;
  (void)replacementRange;
  NSString *value = [string isKindOfClass:[NSString class]]
      ? (NSString *)string
      : [string description];
  [_markedText release];
  _markedText = [value copy];
}

- (NSRange)selectedRange {
  return NSMakeRange(NSNotFound, 0);
}

- (NSRange)markedRange {
  return _markedText.length > 0 ? NSMakeRange(0, _markedText.length)
                                : NSMakeRange(NSNotFound, 0);
}

- (NSAttributedString *)attributedSubstringFromRange:(NSRange)range {
  (void)range;
  return [[[NSAttributedString alloc] initWithString:@""] autorelease];
}

- (NSInteger)length {
  return 0;
}

- (NSInteger)characterIndexForPoint:(NSPoint)point
                           tracking:(IMKLocationToOffsetMappingMode)mappingMode
                      inMarkedRange:(BOOL *)inMarkedRange {
  (void)point;
  (void)mappingMode;
  if (inMarkedRange != NULL) {
    *inMarkedRange = NO;
  }
  return NSNotFound;
}

- (NSDictionary *)attributesForCharacterIndex:(NSUInteger)index
                           lineHeightRectangle:(NSRect *)lineRect {
  (void)index;
  if (lineRect != NULL) {
    *lineRect = NSMakeRect(120, 700, 1, 22);
  }
  return @{};
}

- (NSArray *)validAttributesForMarkedText {
  return @[];
}

- (void)overrideKeyboardWithKeyboardNamed:(NSString *)keyboardUniqueName {
  (void)keyboardUniqueName;
}

- (void)selectInputMode:(NSString *)modeIdentifier {
  (void)modeIdentifier;
}

- (BOOL)supportsUnicode {
  return YES;
}

- (NSString *)bundleIdentifier {
  return @"com.bluuemp.inputmethod.aiime.diagnostic";
}

- (CGWindowLevel)windowLevel {
  return kCGNormalWindowLevel;
}

- (BOOL)supportsProperty:(TSMDocumentPropertyTag)property {
  (void)property;
  return NO;
}

- (NSString *)uniqueClientIdentifierString {
  return @"AIIME-Diagnostic-Client";
}

- (NSString *)stringFromRange:(NSRange)range
                   actualRange:(NSRangePointer)actualRange {
  if (actualRange != NULL) {
    *actualRange = range;
  }
  return @"";
}

- (NSRect)firstRectForCharacterRange:(NSRange)range
                          actualRange:(NSRangePointer)actualRange {
  if (actualRange != NULL) {
    *actualRange = range;
  }
  return NSMakeRect(120, 700, 1, 22);
}

@end

static NSEvent *AIIMEDiagnosticKeyEvent(NSString *characters,
                                        NSUInteger modifierFlags) {
  return [NSEvent keyEventWithType:NSEventTypeKeyDown
                          location:NSZeroPoint
                     modifierFlags:modifierFlags
                         timestamp:0
                      windowNumber:0
                           context:nil
                        characters:characters
       charactersIgnoringModifiers:characters
                         isARepeat:NO
                           keyCode:0];
}

BOOL AIIMEVerifyInputSessionBridge(NSString **errorMessage) {
  [NSApplication sharedApplication];

  Class sessionClass = NSClassFromString(@"AIIMEInputSession");
  if (sessionClass == Nil) {
    if (errorMessage != NULL) {
      *errorMessage = @"AIIMEInputSession is unavailable";
    }
    return NO;
  }

  id<AIIMEInputSessionHandling> session = [[sessionClass alloc] init];
  AIIMEDiagnosticTextClient *client =
      [[AIIMEDiagnosticTextClient alloc] init];
  if (session == nil || client == nil) {
    if (errorMessage != NULL) {
      *errorMessage = @"Could not create the diagnostic input session";
    }
    [session release];
    [client release];
    return NO;
  }

  NSMenu *menu = [session aiimeMenuForClient:client];
  BOOL menuReady = menu.numberOfItems >= 4 &&
      [[menu itemAtIndex:0] action] == @selector(showPreferences:) &&
      [[menu itemAtIndex:1] action] == NSSelectorFromString(@"checkForUpdates:") &&
      [[menu itemAtIndex:3] action] == @selector(openUserDataDirectory:);

  NSEvent *pasteEvent = AIIMEDiagnosticKeyEvent(
      @"v", NSEventModifierFlagCommand);
  BOOL clipboardShortcutsPassThrough = pasteEvent != nil &&
      ![session aiimeHandleEvent:pasteEvent client:client] &&
      ![session aiimeInputText:@"v"
                           key:0
                     modifiers:NSEventModifierFlagCommand
                        client:client] &&
      ![session aiimeCommandNamed:@"paste:" client:client] &&
      client.insertedText.length == 0;

  BOOL handled = YES;
  for (NSString *character in @[@"n", @"i", @"h", @"a", @"o"]) {
    NSEvent *event = AIIMEDiagnosticKeyEvent(character, 0);
    handled = event != nil &&
        [session aiimeHandleEvent:event client:client] && handled;
  }
  NSEvent *spaceEvent = AIIMEDiagnosticKeyEvent(@" ", 0);
  handled = spaceEvent != nil &&
      [session aiimeHandleEvent:spaceEvent client:client] && handled;

  BOOL committed = [client.insertedText isEqualToString:@"你好"];

  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  NSString *quickSendKey = @"shortcut.quickSendEnabled";
  id previousQuickSendValue = [defaults objectForKey:quickSendKey];
  [defaults setBool:YES forKey:quickSendKey];

  AIIMEDiagnosticTextClient *quickSendClient =
      [[AIIMEDiagnosticTextClient alloc] init];
  BOOL quickSendTypingHandled = YES;
  for (NSString *character in @[@"n", @"i", @"h", @"a", @"o"]) {
    NSEvent *event = AIIMEDiagnosticKeyEvent(character, 0);
    quickSendTypingHandled = event != nil &&
        [session aiimeHandleEvent:event client:quickSendClient] &&
        quickSendTypingHandled;
  }
  BOOL quickSendPassedReturn =
      ![session aiimeCommandNamed:@"insertNewline:" client:quickSendClient];
  BOOL quickSendCommitted =
      [quickSendClient.insertedText isEqualToString:@"你好"];
  BOOL quickSendReady = quickSendTypingHandled && quickSendPassedReturn &&
      quickSendCommitted;

  if (previousQuickSendValue != nil) {
    [defaults setObject:previousQuickSendValue forKey:quickSendKey];
  } else {
    [defaults removeObjectForKey:quickSendKey];
  }

  NSString *translationKey = @"ai.translationEnabled";
  NSString *aiAllowedKey = @"ai.allowed";
  NSString *systemTranslationKey = @"ai.systemTranslationEnabled";
  NSString *candidateCountKey = @"candidate.count";
  id previousTranslationValue = [defaults objectForKey:translationKey];
  id previousAIAllowedValue = [defaults objectForKey:aiAllowedKey];
  id previousSystemTranslationValue =
      [defaults objectForKey:systemTranslationKey];
  id previousCandidateCountValue = [defaults objectForKey:candidateCountKey];
  [defaults setBool:YES forKey:translationKey];
  [defaults setBool:NO forKey:aiAllowedKey];
  [defaults setBool:NO forKey:systemTranslationKey];
  [defaults setInteger:9 forKey:candidateCountKey];

  AIIMEDiagnosticTextClient *translationClient =
      [[AIIMEDiagnosticTextClient alloc] init];
  BOOL translationTypingHandled = YES;
  for (NSString *character in @[@"c", @"e", @"s", @"h", @"i"]) {
    NSEvent *event = AIIMEDiagnosticKeyEvent(character, 0);
    translationTypingHandled = event != nil &&
        [session aiimeHandleEvent:event client:translationClient] &&
        translationTypingHandled;
  }
  NSArray<NSString *> *automaticPresentation =
      [session aiimeDiagnosticCandidatePresentation];
  BOOL automaticBilingualReady =
      [automaticPresentation containsObject:@"测试\ttest"];
  NSEvent *translationShortcutEvent = AIIMEDiagnosticKeyEvent(
      @"\t", NSEventModifierFlagShift);
  BOOL translationShortcutHandled = translationShortcutEvent != nil &&
      [session aiimeHandleEvent:translationShortcutEvent
                         client:translationClient];
  NSEvent *translationSelectionEvent = AIIMEDiagnosticKeyEvent(@"1", 0);
  BOOL translationSelectionHandled = translationSelectionEvent != nil &&
      [session aiimeHandleEvent:translationSelectionEvent
                         client:translationClient];
  BOOL translationReady = translationTypingHandled &&
      translationShortcutHandled && translationSelectionHandled &&
      [translationClient.insertedText isEqualToString:@"test"];

  AIIMEDiagnosticTextClient *fullPageClient =
      [[AIIMEDiagnosticTextClient alloc] init];
  BOOL fullPageTypingHandled = YES;
  for (NSString *character in @[@"f", @"a", @"n", @"y", @"i"]) {
    NSEvent *event = AIIMEDiagnosticKeyEvent(character, 0);
    fullPageTypingHandled = event != nil &&
        [session aiimeHandleEvent:event client:fullPageClient] &&
        fullPageTypingHandled;
  }
  NSArray<NSString *> *fullPagePresentation =
      [session aiimeDiagnosticCandidatePresentation];
  BOOL fullPageBilingualReady = fullPagePresentation.count == 9;
  for (NSString *row in fullPagePresentation) {
    NSRange separator = [row rangeOfString:@"\t"];
    fullPageBilingualReady = fullPageBilingualReady &&
        separator.location != NSNotFound &&
        separator.location + separator.length < row.length;
  }
  fullPageBilingualReady = fullPageBilingualReady && fullPageTypingHandled;
  [session aiimeDeactivateWithClient:fullPageClient];

  AIIMEDiagnosticTextClient *loginClient =
      [[AIIMEDiagnosticTextClient alloc] init];
  BOOL loginTypingHandled = YES;
  for (NSString *character in @[@"d", @"e", @"n", @"g", @"l", @"u"]) {
    NSEvent *event = AIIMEDiagnosticKeyEvent(character, 0);
    loginTypingHandled = event != nil &&
        [session aiimeHandleEvent:event client:loginClient] &&
        loginTypingHandled;
  }
  NSArray<NSString *> *loginPresentation =
      [session aiimeDiagnosticCandidatePresentation];
  BOOL loginTranslationReady = loginTypingHandled &&
      [loginPresentation containsObject:
          @"登录\tto register · to log in"];
  [session aiimeDeactivateWithClient:loginClient];

  AIIMEDiagnosticTextClient *englishClient =
      [[AIIMEDiagnosticTextClient alloc] init];
  BOOL englishTypingHandled = YES;
  for (NSString *character in @[@"n", @"i", @"c", @"e"]) {
    NSEvent *event = AIIMEDiagnosticKeyEvent(character, 0);
    englishTypingHandled = event != nil &&
        [session aiimeHandleEvent:event client:englishClient] &&
        englishTypingHandled;
  }
  NSEvent *englishSelectionEvent = AIIMEDiagnosticKeyEvent(@"2", 0);
  BOOL englishSelectionHandled = englishSelectionEvent != nil &&
      [session aiimeHandleEvent:englishSelectionEvent client:englishClient];
  BOOL englishReady = englishTypingHandled && englishSelectionHandled &&
      [englishClient.insertedText isEqualToString:@"nice"];

  NSArray *preferenceKeys = @[
    translationKey, aiAllowedKey, systemTranslationKey, candidateCountKey
  ];
  NSArray *previousPreferenceValues = @[
    previousTranslationValue ?: [NSNull null],
    previousAIAllowedValue ?: [NSNull null],
    previousSystemTranslationValue ?: [NSNull null],
    previousCandidateCountValue ?: [NSNull null]
  ];
  for (NSUInteger index = 0; index < preferenceKeys.count; index++) {
    id value = [previousPreferenceValues objectAtIndex:index];
    NSString *key = [preferenceKeys objectAtIndex:index];
    if (value == [NSNull null]) {
      [defaults removeObjectForKey:key];
    } else {
      [defaults setObject:value forKey:key];
    }
  }

  if ((!handled || !committed || !menuReady ||
       !clipboardShortcutsPassThrough || !quickSendReady ||
       !translationReady || !automaticBilingualReady ||
       !fullPageBilingualReady || !loginTranslationReady || !englishReady) &&
      errorMessage != NULL) {
    *errorMessage = [NSString stringWithFormat:
        @"Expected 你好, got %@ (handled=%@, menu=%@, clipboard=%@, quickSend=%@, translation=%@, automaticBilingual=%@, fullPageBilingual=%@, loginTranslation=%@, english=%@)",
        client.insertedText,
        handled ? @"true" : @"false",
        menuReady ? @"true" : @"false",
        clipboardShortcutsPassThrough ? @"true" : @"false",
        quickSendReady ? @"true" : @"false",
        translationReady ? @"true" : @"false",
        automaticBilingualReady ? @"true" : @"false",
        fullPageBilingualReady ? @"true" : @"false",
        loginTranslationReady ? @"true" : @"false",
        englishReady ? @"true" : @"false"];
  }

  [session aiimeDeactivateWithClient:client];
  [englishClient release];
  [loginClient release];
  [fullPageClient release];
  [translationClient release];
  [quickSendClient release];
  [session release];
  [client release];
  return handled && committed && menuReady && clipboardShortcutsPassThrough &&
      quickSendReady && translationReady && automaticBilingualReady &&
      fullPageBilingualReady && loginTranslationReady && englishReady;
}
