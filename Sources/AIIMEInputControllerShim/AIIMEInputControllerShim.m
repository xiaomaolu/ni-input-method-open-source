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

BOOL AIIMEPerformTextInputCommand(id textInputClient, SEL command) {
  if (textInputClient == nil || command == NULL ||
      ![textInputClient respondsToSelector:@selector(doCommandBySelector:)]) {
    return NO;
  }
  [(id<NSTextInputClient>)textInputClient doCommandBySelector:command];
  return YES;
}

@interface AIIMEDiagnosticTextClient : NSObject <IMKTextInput> {
 @private
  NSString *_markedText;
  NSString *_insertedText;
  NSMutableString *_documentText;
  NSRange _selectionRange;
  NSRange _markedDocumentRange;
  BOOL _ignoresExplicitReplacementRanges;
  NSUInteger _insertTextCallCount;
  NSUInteger _commandCallCount;
}

@property(nonatomic, readonly) NSString *markedText;
@property(nonatomic, readonly) NSString *insertedText;
@property(nonatomic, readonly) NSString *documentText;
@property(nonatomic, readonly) NSUInteger insertTextCallCount;
@property(nonatomic, readonly) NSUInteger commandCallCount;

- (instancetype)initWithText:(NSString *)text;
- (instancetype)initWithText:(NSString *)text
    ignoringExplicitReplacementRanges:(BOOL)ignoresExplicitReplacementRanges;

@end


@implementation AIIMEDiagnosticTextClient

- (instancetype)init {
  return [self initWithText:@""];
}

- (instancetype)initWithText:(NSString *)text {
  return [self initWithText:text ignoringExplicitReplacementRanges:NO];
}

- (instancetype)initWithText:(NSString *)text
    ignoringExplicitReplacementRanges:(BOOL)ignoresExplicitReplacementRanges {
  self = [super init];
  if (self) {
    _markedText = [@"" copy];
    _insertedText = [@"" copy];
    _documentText = [[NSMutableString alloc]
        initWithString:text != nil ? text : @""];
    _selectionRange = NSMakeRange(_documentText.length, 0);
    _markedDocumentRange = NSMakeRange(NSNotFound, 0);
    _ignoresExplicitReplacementRanges = ignoresExplicitReplacementRanges;
    _insertTextCallCount = 0;
    _commandCallCount = 0;
  }
  return self;
}

- (void)dealloc {
  [_markedText release];
  [_insertedText release];
  [_documentText release];
  [super dealloc];
}

- (NSString *)markedText {
  return _markedText;
}

- (NSString *)insertedText {
  return _insertedText;
}

- (NSString *)documentText {
  return _documentText;
}

- (NSUInteger)insertTextCallCount {
  return _insertTextCallCount;
}

- (NSUInteger)commandCallCount {
  return _commandCallCount;
}

- (NSString *)plainTextFromValue:(id)value {
  if ([value isKindOfClass:[NSString class]]) {
    return (NSString *)value;
  }
  if ([value isKindOfClass:[NSAttributedString class]]) {
    return [(NSAttributedString *)value string];
  }
  return [value description];
}

- (NSRange)effectiveReplacementRange:(NSRange)replacementRange {
  if (!_ignoresExplicitReplacementRanges &&
      replacementRange.location != NSNotFound &&
      NSMaxRange(replacementRange) <= _documentText.length) {
    return replacementRange;
  }
  if (_markedDocumentRange.location != NSNotFound &&
      NSMaxRange(_markedDocumentRange) <= _documentText.length) {
    return _markedDocumentRange;
  }
  if (_selectionRange.location != NSNotFound &&
      NSMaxRange(_selectionRange) <= _documentText.length) {
    return _selectionRange;
  }
  return NSMakeRange(_documentText.length, 0);
}

- (void)insertText:(id)string replacementRange:(NSRange)replacementRange {
  _insertTextCallCount += 1;
  NSString *value = [self plainTextFromValue:string];
  NSRange target = [self effectiveReplacementRange:replacementRange];
  [_documentText replaceCharactersInRange:target withString:value];
  _selectionRange = NSMakeRange(target.location + value.length, 0);
  _markedDocumentRange = NSMakeRange(NSNotFound, 0);
  [_markedText release];
  _markedText = [@"" copy];
  [_insertedText release];
  _insertedText = [value copy];
}

- (void)doCommandBySelector:(SEL)selector {
  _commandCallCount += 1;
  if (_selectionRange.location == NSNotFound) {
    return;
  }

  if (selector == @selector(moveBackwardAndModifySelection:)) {
    NSUInteger anchor = NSMaxRange(_selectionRange);
    if (_selectionRange.location == 0) {
      return;
    }
    NSRange previous = [_documentText
        rangeOfComposedCharacterSequenceAtIndex:_selectionRange.location - 1];
    _selectionRange = NSMakeRange(previous.location,
                                  anchor - previous.location);
    return;
  }

  if (selector == @selector(moveForward:)) {
    if (_selectionRange.length > 0) {
      _selectionRange = NSMakeRange(NSMaxRange(_selectionRange), 0);
      return;
    }
    if (_selectionRange.location < _documentText.length) {
      NSRange next = [_documentText
          rangeOfComposedCharacterSequenceAtIndex:_selectionRange.location];
      _selectionRange = NSMakeRange(NSMaxRange(next), 0);
    }
    return;
  }

  if (selector == @selector(moveBackward:)) {
    if (_selectionRange.length > 0) {
      _selectionRange = NSMakeRange(_selectionRange.location, 0);
      return;
    }
    if (_selectionRange.location > 0) {
      NSRange previous = [_documentText
          rangeOfComposedCharacterSequenceAtIndex:_selectionRange.location - 1];
      _selectionRange = NSMakeRange(previous.location, 0);
    }
  }
}

- (void)setMarkedText:(id)string
        selectionRange:(NSRange)selectionRange
      replacementRange:(NSRange)replacementRange {
  NSString *value = [self plainTextFromValue:string];
  NSRange target = [self effectiveReplacementRange:replacementRange];
  [_documentText replaceCharactersInRange:target withString:value];
  if (value.length > 0) {
    _markedDocumentRange = NSMakeRange(target.location, value.length);
    NSUInteger relativeLocation = MIN(selectionRange.location, value.length);
    NSUInteger maximumSelectionLength = value.length - relativeLocation;
    _selectionRange = NSMakeRange(
        target.location + relativeLocation,
        MIN(selectionRange.length, maximumSelectionLength));
  } else {
    _markedDocumentRange = NSMakeRange(NSNotFound, 0);
    _selectionRange = NSMakeRange(target.location, 0);
  }
  [_markedText release];
  _markedText = [value copy];
}

- (NSRange)selectedRange {
  return _selectionRange;
}

- (NSRange)markedRange {
  return _markedDocumentRange;
}

- (NSAttributedString *)attributedSubstringFromRange:(NSRange)range {
  if (range.location == NSNotFound || NSMaxRange(range) > _documentText.length) {
    return nil;
  }
  return [[[NSAttributedString alloc]
      initWithString:[_documentText substringWithRange:range]] autorelease];
}

- (NSInteger)length {
  return _documentText.length;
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
  if (range.location == NSNotFound || NSMaxRange(range) > _documentText.length) {
    if (actualRange != NULL) {
      *actualRange = NSMakeRange(NSNotFound, 0);
    }
    return nil;
  }
  if (actualRange != NULL) {
    *actualRange = range;
  }
  return [_documentText substringWithRange:range];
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
  BOOL menuReady = menu.numberOfItems >= 6 &&
      [[menu itemAtIndex:0] action] ==
          NSSelectorFromString(@"toggleTranslationInputMode:") &&
      [[menu itemAtIndex:0] target] == session &&
      [[menu itemAtIndex:2] action] == @selector(showPreferences:) &&
      [[menu itemAtIndex:3] action] == NSSelectorFromString(@"checkForUpdates:") &&
      [[menu itemAtIndex:5] action] == @selector(openUserDataDirectory:);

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
  NSString *tripleSpaceKey = @"shortcut.translationInputTripleSpaceEnabled";
  NSString *inlineTranslationShortcutKey =
      @"shortcut.inlineTranslationShortcut";
  NSString *translationInteractionModeKey =
      @"shortcut.translationInteractionMode";
  id previousTranslationValue = [defaults objectForKey:translationKey];
  id previousAIAllowedValue = [defaults objectForKey:aiAllowedKey];
  id previousSystemTranslationValue =
      [defaults objectForKey:systemTranslationKey];
  id previousCandidateCountValue = [defaults objectForKey:candidateCountKey];
  id previousTripleSpaceValue = [defaults objectForKey:tripleSpaceKey];
  id previousInlineTranslationShortcutValue =
      [defaults objectForKey:inlineTranslationShortcutKey];
  id previousTranslationInteractionModeValue =
      [defaults objectForKey:translationInteractionModeKey];
  [defaults setBool:YES forKey:translationKey];
  [defaults setBool:NO forKey:aiAllowedKey];
  [defaults setBool:NO forKey:systemTranslationKey];
  [defaults setInteger:9 forKey:candidateCountKey];
  [defaults setBool:YES forKey:tripleSpaceKey];
  [defaults setObject:@"tripleSpace" forKey:inlineTranslationShortcutKey];
  [defaults setObject:@"continuousInput"
               forKey:translationInteractionModeKey];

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
  NSEvent *nextPageBracketEvent = AIIMEDiagnosticKeyEvent(@"]", 0);
  BOOL nextPageBracketHandled = nextPageBracketEvent != nil &&
      [session aiimeHandleEvent:nextPageBracketEvent client:fullPageClient];
  NSArray<NSString *> *nextPagePresentation =
      [session aiimeDiagnosticCandidatePresentation];
  NSEvent *previousPageBracketEvent = AIIMEDiagnosticKeyEvent(@"[", 0);
  BOOL previousPageBracketHandled = previousPageBracketEvent != nil &&
      [session aiimeHandleEvent:previousPageBracketEvent
                         client:fullPageClient];
  NSArray<NSString *> *returnedPagePresentation =
      [session aiimeDiagnosticCandidatePresentation];
  BOOL bracketPagingReady = nextPageBracketHandled &&
      previousPageBracketHandled &&
      ![nextPagePresentation isEqualToArray:fullPagePresentation] &&
      [returnedPagePresentation isEqualToArray:fullPagePresentation];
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

  AIIMEDiagnosticTextClient *translationInputClient =
      [[AIIMEDiagnosticTextClient alloc] init];
  BOOL translationInputReady = YES;
  for (NSUInteger index = 0; index < 3; index++) {
    NSEvent *event = AIIMEDiagnosticKeyEvent(@" ", 0);
    translationInputReady = event != nil &&
        [session aiimeHandleEvent:event client:translationInputClient] &&
        translationInputReady;
  }
  for (NSString *character in @[@"c", @"e", @"s", @"h", @"i"]) {
    NSEvent *event = AIIMEDiagnosticKeyEvent(character, 0);
    translationInputReady = event != nil &&
        [session aiimeHandleEvent:event client:translationInputClient] &&
        translationInputReady;
  }
  NSEvent *translationInputSelectionEvent = AIIMEDiagnosticKeyEvent(@" ", 0);
  translationInputReady = translationInputSelectionEvent != nil &&
      [session aiimeHandleEvent:translationInputSelectionEvent
                         client:translationInputClient] &&
      translationInputReady &&
      [translationInputClient.markedText isEqualToString:@"test"];
  NSEvent *translationInputCommitEvent = AIIMEDiagnosticKeyEvent(@"\r", 0);
  translationInputReady = translationInputCommitEvent != nil &&
      [session aiimeHandleEvent:translationInputCommitEvent
                         client:translationInputClient] &&
      translationInputReady &&
      [translationInputClient.insertedText isEqualToString:@"test"];

  BOOL reverseTranslationReady = YES;
  for (NSString *character in @[@"n", @"i", @"c", @"e"]) {
    NSEvent *event = AIIMEDiagnosticKeyEvent(character, 0);
    reverseTranslationReady = event != nil &&
        [session aiimeHandleEvent:event client:translationInputClient] &&
        reverseTranslationReady;
  }
  NSEvent *reverseSelectionEvent = AIIMEDiagnosticKeyEvent(@" ", 0);
  reverseTranslationReady = reverseSelectionEvent != nil &&
      [session aiimeHandleEvent:reverseSelectionEvent
                         client:translationInputClient] &&
      reverseTranslationReady;
  NSCharacterSet *hanCharacters = [NSCharacterSet characterSetWithRange:
      NSMakeRange(0x4E00, 0x9FFF - 0x4E00 + 1)];
  reverseTranslationReady = reverseTranslationReady &&
      [translationInputClient.markedText
          rangeOfCharacterFromSet:hanCharacters].location != NSNotFound;
  NSEvent *reverseCommitEvent = AIIMEDiagnosticKeyEvent(@"\r", 0);
  reverseTranslationReady = reverseCommitEvent != nil &&
      [session aiimeHandleEvent:reverseCommitEvent
                         client:translationInputClient] &&
      reverseTranslationReady;
  translationInputReady = translationInputReady && reverseTranslationReady;
  for (NSUInteger index = 0; index < 3; index++) {
    NSEvent *event = AIIMEDiagnosticKeyEvent(@" ", 0);
    translationInputReady = event != nil &&
        [session aiimeHandleEvent:event client:translationInputClient] &&
        translationInputReady;
  }
  NSMenu *translationInputMenu =
      [session aiimeMenuForClient:translationInputClient];
  translationInputReady = translationInputReady &&
      [translationInputMenu itemAtIndex:0].state == NSControlStateValueOff;
  NSMenuItem *translationInputMenuItem = [translationInputMenu itemAtIndex:0];
  BOOL menuToggleOn = [NSApp sendAction:translationInputMenuItem.action
                                     to:translationInputMenuItem.target
                                   from:translationInputMenuItem] &&
      translationInputMenuItem.state == NSControlStateValueOn;
  BOOL menuToggleOff = [NSApp sendAction:translationInputMenuItem.action
                                      to:translationInputMenuItem.target
                                    from:translationInputMenuItem] &&
      translationInputMenuItem.state == NSControlStateValueOff;
  translationInputReady = translationInputReady && menuToggleOn && menuToggleOff;

  [defaults setObject:@"inlineReplacement"
               forKey:translationInteractionModeKey];
  AIIMEDiagnosticTextClient *inlineTranslationClient =
      [[AIIMEDiagnosticTextClient alloc]
          initWithText:@"测试"
          ignoringExplicitReplacementRanges:YES];
  BOOL inlineTranslationReady = YES;
  for (NSUInteger index = 0; index < 3; index++) {
    NSEvent *event = AIIMEDiagnosticKeyEvent(@" ", 0);
    inlineTranslationReady = event != nil &&
        [session aiimeHandleEvent:event client:inlineTranslationClient] &&
        inlineTranslationReady;
  }
  NSDate *inlineTranslationDeadline =
      [NSDate dateWithTimeIntervalSinceNow:0.5];
  while (![inlineTranslationClient.documentText isEqualToString:@"test"] &&
         inlineTranslationDeadline.timeIntervalSinceNow > 0) {
    [[NSRunLoop currentRunLoop]
        runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
  }
  inlineTranslationReady = inlineTranslationReady &&
      [inlineTranslationClient.documentText isEqualToString:@"test"] &&
      [inlineTranslationClient.insertedText isEqualToString:@"test"] &&
      inlineTranslationClient.insertTextCallCount == 1 &&
      inlineTranslationClient.commandCallCount == 2 &&
      inlineTranslationClient.markedText.length == 0;

  [defaults setObject:@"controlOptionT"
               forKey:inlineTranslationShortcutKey];
  AIIMEDiagnosticTextClient *directInlineTranslationClient =
      [[AIIMEDiagnosticTextClient alloc]
          initWithText:@"测试"
          ignoringExplicitReplacementRanges:YES];
  NSEvent *directInlineTranslationEvent = AIIMEDiagnosticKeyEvent(
      @"t", NSEventModifierFlagControl | NSEventModifierFlagOption);
  BOOL directInlineTranslationReady = directInlineTranslationEvent != nil &&
      [session aiimeHandleEvent:directInlineTranslationEvent
                         client:directInlineTranslationClient];
  NSDate *directInlineTranslationDeadline =
      [NSDate dateWithTimeIntervalSinceNow:0.5];
  while (![directInlineTranslationClient.documentText
               isEqualToString:@"test"] &&
         directInlineTranslationDeadline.timeIntervalSinceNow > 0) {
    [[NSRunLoop currentRunLoop]
        runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
  }
  directInlineTranslationReady = directInlineTranslationReady &&
      [directInlineTranslationClient.documentText isEqualToString:@"test"] &&
      directInlineTranslationClient.insertTextCallCount == 1 &&
      directInlineTranslationClient.commandCallCount == 2 &&
      directInlineTranslationClient.markedText.length == 0;

  NSArray *preferenceKeys = @[
    translationKey, aiAllowedKey, systemTranslationKey, candidateCountKey,
    tripleSpaceKey, inlineTranslationShortcutKey, translationInteractionModeKey
  ];
  NSArray *previousPreferenceValues = @[
    previousTranslationValue ?: [NSNull null],
    previousAIAllowedValue ?: [NSNull null],
    previousSystemTranslationValue ?: [NSNull null],
    previousCandidateCountValue ?: [NSNull null],
    previousTripleSpaceValue ?: [NSNull null],
    previousInlineTranslationShortcutValue ?: [NSNull null],
    previousTranslationInteractionModeValue ?: [NSNull null]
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
       !fullPageBilingualReady || !bracketPagingReady ||
       !loginTranslationReady || !englishReady || !translationInputReady ||
       !inlineTranslationReady || !directInlineTranslationReady) &&
      errorMessage != NULL) {
    *errorMessage = [NSString stringWithFormat:
        @"Expected 你好, got %@ (handled=%@, menu=%@, clipboard=%@, quickSend=%@, translation=%@, automaticBilingual=%@, fullPageBilingual=%@, bracketPaging=%@, loginTranslation=%@, english=%@, translationInput=%@, inlineTranslation=%@, directInlineTranslation=%@)",
        client.insertedText,
        handled ? @"true" : @"false",
        menuReady ? @"true" : @"false",
        clipboardShortcutsPassThrough ? @"true" : @"false",
        quickSendReady ? @"true" : @"false",
        translationReady ? @"true" : @"false",
        automaticBilingualReady ? @"true" : @"false",
        fullPageBilingualReady ? @"true" : @"false",
        bracketPagingReady ? @"true" : @"false",
        loginTranslationReady ? @"true" : @"false",
        englishReady ? @"true" : @"false",
        translationInputReady ? @"true" : @"false",
        inlineTranslationReady ? @"true" : @"false",
        directInlineTranslationReady ? @"true" : @"false"];
  }

  [session aiimeDeactivateWithClient:client];
  [directInlineTranslationClient release];
  [inlineTranslationClient release];
  [translationInputClient release];
  [englishClient release];
  [loginClient release];
  [fullPageClient release];
  [translationClient release];
  [quickSendClient release];
  [session release];
  [client release];
  return handled && committed && menuReady && clipboardShortcutsPassThrough &&
      quickSendReady && translationReady && automaticBilingualReady &&
      fullPageBilingualReady && bracketPagingReady && loginTranslationReady &&
      englishReady && translationInputReady && inlineTranslationReady &&
      directInlineTranslationReady;
}
