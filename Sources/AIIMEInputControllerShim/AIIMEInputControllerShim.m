#import "AIIMEInputControllerShim.h"

#import <AppKit/AppKit.h>
#import <InputMethodKit/InputMethodKit.h>
#import <os/log.h>

@protocol AIIMEInputSessionHandling <NSObject>

- (void)aiimeActivateWithClient:(nullable id)client;
- (void)aiimeDeactivateWithClient:(nullable id)client;
- (void)aiimeCommitWithClient:(nullable id)client;
- (NSUInteger)aiimeRecognizedEventsForClient:(nullable id)client;
- (BOOL)aiimeVerifySyntheticSelectionPassThroughWithClient:(nullable id)client;
- (BOOL)aiimeHandleEvent:(nullable NSEvent *)event client:(nullable id)client;
- (BOOL)aiimeInputText:(nullable NSString *)text client:(nullable id)client;
- (BOOL)aiimeInputText:(nullable NSString *)text
                   key:(NSInteger)keyCode
             modifiers:(NSUInteger)flags
                client:(nullable id)client;
- (BOOL)aiimeCommandNamed:(NSString *)selectorName
                   client:(nullable id)client;
- (NSMenu *)aiimeMenuForClient:(nullable id)client;
- (BOOL)aiimeSelectInputLanguageWithIdentifier:(NSString *)identifier
                                         client:(nullable id)client;
- (BOOL)aiimeToggleTranslationInputModeWithClient:(nullable id)client;
- (void)aiimeShowPreferencesWithClient:(nullable id)client;
- (void)aiimeOpenUserDataDirectoryWithClient:(nullable id)client;
- (void)aiimeHidePalettes;
- (NSArray<NSString *> *)aiimeDiagnosticCandidatePresentation;
- (NSString *)aiimeDiagnosticCandidateWindowIdentity;
- (BOOL)aiimeDiagnosticAsyncCandidateStability;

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

- (void)toggleTranslationInputMode:(id)sender {
  BOOL enabled = [_inputSession
      aiimeToggleTranslationInputModeWithClient:[self client]];

  NSMenuItem *menuItem = nil;
  if ([sender isKindOfClass:[NSMenuItem class]]) {
    menuItem = (NSMenuItem *)sender;
  } else if ([sender isKindOfClass:[NSDictionary class]]) {
    id candidate = [(NSDictionary *)sender objectForKey:kIMKCommandMenuItemName];
    if ([candidate isKindOfClass:[NSMenuItem class]]) {
      menuItem = (NSMenuItem *)candidate;
    }
  }
  menuItem.state = enabled ? NSControlStateValueOn : NSControlStateValueOff;
  menuItem.title = enabled ? @"持续翻译输入模式　　开"
                           : @"持续翻译输入模式　　关";
  menuItem.badge = [[[NSMenuItemBadge alloc]
      initWithString:(enabled ? @"开" : @"关")] autorelease];
}

- (void)selectInputLanguage:(id)sender {
  NSMenuItem *menuItem = nil;
  if ([sender isKindOfClass:[NSMenuItem class]]) {
    menuItem = (NSMenuItem *)sender;
  } else if ([sender isKindOfClass:[NSDictionary class]]) {
    id candidate = [(NSDictionary *)sender objectForKey:kIMKCommandMenuItemName];
    if ([candidate isKindOfClass:[NSMenuItem class]]) {
      menuItem = (NSMenuItem *)candidate;
    }
  }
  NSString *identifier = [menuItem.representedObject isKindOfClass:NSString.class]
      ? (NSString *)menuItem.representedObject
      : nil;
  if (identifier.length > 0) {
    [_inputSession aiimeSelectInputLanguageWithIdentifier:identifier
                                                    client:[self client]];
  }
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
  NSUInteger _lastAttributeIndex;
}

@property(nonatomic, readonly) NSString *markedText;
@property(nonatomic, readonly) NSString *insertedText;
@property(nonatomic, readonly) NSString *documentText;
@property(nonatomic, readonly) NSUInteger insertTextCallCount;
@property(nonatomic, readonly) NSUInteger commandCallCount;
@property(nonatomic, readonly) NSUInteger lastAttributeIndex;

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
    _lastAttributeIndex = NSNotFound;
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

- (NSUInteger)lastAttributeIndex {
  return _lastAttributeIndex;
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
  _lastAttributeIndex = index;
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

  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  NSString *inputLanguageKey = @"input.language";
  id previousInputLanguageValue = [defaults objectForKey:inputLanguageKey];
  [defaults setObject:@"zh-Hans" forKey:inputLanguageKey];

  Class sessionClass = NSClassFromString(@"AIIMEInputSession");
  if (sessionClass == Nil) {
    if (errorMessage != NULL) {
      *errorMessage = @"AIIMEInputSession is unavailable";
    }
    if (previousInputLanguageValue != nil) {
      [defaults setObject:previousInputLanguageValue forKey:inputLanguageKey];
    } else {
      [defaults removeObjectForKey:inputLanguageKey];
    }
    return NO;
  }

  id<AIIMEInputSessionHandling> session = [[sessionClass alloc] init];
  id<AIIMEInputSessionHandling> secondSession = [[sessionClass alloc] init];
  AIIMEDiagnosticTextClient *client =
      [[AIIMEDiagnosticTextClient alloc] init];
  if (session == nil || secondSession == nil || client == nil) {
    if (errorMessage != NULL) {
      *errorMessage = @"Could not create the diagnostic input session";
    }
    [session release];
    [secondSession release];
    [client release];
    if (previousInputLanguageValue != nil) {
      [defaults setObject:previousInputLanguageValue forKey:inputLanguageKey];
    } else {
      [defaults removeObjectForKey:inputLanguageKey];
    }
    return NO;
  }

  NSString *candidateWindowIdentity =
      [session aiimeDiagnosticCandidateWindowIdentity];
  NSString *secondCandidateWindowIdentity =
      [secondSession aiimeDiagnosticCandidateWindowIdentity];
  BOOL candidateWindowSessionIsolation =
      candidateWindowIdentity.length > 0 &&
      secondCandidateWindowIdentity.length > 0 &&
      ![candidateWindowIdentity isEqualToString:secondCandidateWindowIdentity] &&
      [session aiimeDiagnosticAsyncCandidateStability];

  NSMenu *menu = [session aiimeMenuForClient:client];
  NSMenuItem *languageMenuItem = [menu itemAtIndex:0];
  NSMenuItem *translationMenuItem = [menu itemAtIndex:1];
  BOOL menuReady = menu.numberOfItems >= 7 &&
      languageMenuItem.submenu.numberOfItems == 4 &&
      [[[languageMenuItem.submenu itemAtIndex:0] representedObject]
          isEqualToString:@"zh-Hans"] &&
      [[languageMenuItem.submenu itemAtIndex:0] action] ==
          NSSelectorFromString(@"selectInputLanguage:") &&
      [[languageMenuItem.submenu itemAtIndex:0] target] == session &&
      [languageMenuItem.submenu itemAtIndex:0].state == NSControlStateValueOn &&
      [translationMenuItem action] ==
          NSSelectorFromString(@"toggleTranslationInputMode:") &&
      [translationMenuItem target] == session &&
      [translationMenuItem.title hasSuffix:@"关"] &&
      [translationMenuItem.badge.stringValue isEqualToString:@"关"] &&
      [[menu itemAtIndex:3] action] == @selector(showPreferences:) &&
      [[menu itemAtIndex:4] action] == NSSelectorFromString(@"checkForUpdates:") &&
      [[menu itemAtIndex:6] action] == @selector(openUserDataDirectory:);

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

  AIIMEDiagnosticTextClient *commitCompositionClient =
      [[AIIMEDiagnosticTextClient alloc] init];
  BOOL batchedInputHandled =
      [session aiimeInputText:@"nihao"
                          key:0
                    modifiers:0
                       client:commitCompositionClient];
  BOOL caretAnchorsAtDocumentIndexZero =
      commitCompositionClient.lastAttributeIndex == 0;
  [session aiimeCommitWithClient:commitCompositionClient];
  BOOL unfinishedCommitReady = batchedInputHandled &&
      caretAnchorsAtDocumentIndexZero &&
      [commitCompositionClient.insertedText isEqualToString:@"nihao"];

  AIIMEDiagnosticTextClient *deactivateCompositionClient =
      [[AIIMEDiagnosticTextClient alloc] init];
  BOOL deactivateTypingHandled =
      [session aiimeInputText:@"ceshi"
                          key:0
                    modifiers:0
                       client:deactivateCompositionClient];
  [session aiimeDeactivateWithClient:deactivateCompositionClient];
  BOOL unfinishedDeactivateReady = deactivateTypingHandled &&
      [deactivateCompositionClient.insertedText isEqualToString:@"ceshi"];

  AIIMEDiagnosticTextClient *mixedUnicodeClient =
      [[AIIMEDiagnosticTextClient alloc] init];
  BOOL mixedUnicodePassedThrough =
      ![session aiimeInputText:@"n你"
                           key:0
                     modifiers:0
                        client:mixedUnicodeClient] &&
      mixedUnicodeClient.documentText.length == 0;
  BOOL lifecycleReady = unfinishedCommitReady && unfinishedDeactivateReady &&
      mixedUnicodePassedThrough;

  NSString *symbolPaletteKey = @"shortcut.symbolPalette";
  id previousSymbolPaletteValue = [defaults objectForKey:symbolPaletteKey];
  [defaults setObject:@"#" forKey:symbolPaletteKey];
  AIIMEDiagnosticTextClient *symbolPaletteClient =
      [[AIIMEDiagnosticTextClient alloc] init];
  NSEvent *openSymbolPaletteEvent = AIIMEDiagnosticKeyEvent(
      @"#", NSEventModifierFlagShift);
  BOOL symbolPaletteReady = openSymbolPaletteEvent != nil &&
      [session aiimeHandleEvent:openSymbolPaletteEvent
                         client:symbolPaletteClient] &&
      symbolPaletteClient.insertedText.length == 0 &&
      symbolPaletteClient.markedText.length == 0;
  NSArray<NSString *> *firstSymbolPage =
      [session aiimeDiagnosticCandidatePresentation];
  NSInteger expectedSymbolCount = MAX(3, MIN(9, [defaults integerForKey:@"candidate.count"]));
  symbolPaletteReady = symbolPaletteReady && firstSymbolPage.count == expectedSymbolCount &&
      [[firstSymbolPage firstObject] isEqualToString:@"#\t井号"];
  NSEvent *nextSymbolPageEvent = AIIMEDiagnosticKeyEvent(@"]", 0);
  symbolPaletteReady = nextSymbolPageEvent != nil &&
      [session aiimeHandleEvent:nextSymbolPageEvent
                         client:symbolPaletteClient] &&
      symbolPaletteReady;
  NSArray<NSString *> *secondSymbolPage =
      [session aiimeDiagnosticCandidatePresentation];
  symbolPaletteReady = symbolPaletteReady &&
      ![secondSymbolPage isEqualToArray:firstSymbolPage];
  NSEvent *previousSymbolPageEvent = AIIMEDiagnosticKeyEvent(@"[", 0);
  symbolPaletteReady = previousSymbolPageEvent != nil &&
      [session aiimeHandleEvent:previousSymbolPageEvent
                         client:symbolPaletteClient] &&
      symbolPaletteReady &&
      [[session aiimeDiagnosticCandidatePresentation]
          isEqualToArray:firstSymbolPage];
  NSEvent *symbolSelectionEvent = AIIMEDiagnosticKeyEvent(@"2", 0);
  symbolPaletteReady = symbolSelectionEvent != nil &&
      [session aiimeHandleEvent:symbolSelectionEvent
                         client:symbolPaletteClient] &&
      symbolPaletteReady &&
      [symbolPaletteClient.insertedText isEqualToString:@"@"];

  AIIMEDiagnosticTextClient *literalSymbolClient =
      [[AIIMEDiagnosticTextClient alloc] init];
  NSEvent *literalSymbolOpenEvent = AIIMEDiagnosticKeyEvent(
      @"#", NSEventModifierFlagShift);
  NSEvent *literalSymbolCommitEvent = AIIMEDiagnosticKeyEvent(
      @"#", NSEventModifierFlagShift);
  symbolPaletteReady = literalSymbolOpenEvent != nil &&
      literalSymbolCommitEvent != nil &&
      [session aiimeHandleEvent:literalSymbolOpenEvent
                         client:literalSymbolClient] &&
      [session aiimeHandleEvent:literalSymbolCommitEvent
                         client:literalSymbolClient] &&
      symbolPaletteReady &&
      [literalSymbolClient.insertedText isEqualToString:@"#"];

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
  NSInteger expectedFullPageCount = MAX(3, MIN(9, [defaults integerForKey:candidateCountKey]));
  BOOL fullPageBilingualReady = fullPagePresentation.count == expectedFullPageCount;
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
      [translationInputMenu itemAtIndex:1].state == NSControlStateValueOff;
  NSMenuItem *translationInputMenuItem = [translationInputMenu itemAtIndex:1];
  BOOL menuToggleOn = [NSApp sendAction:translationInputMenuItem.action
                                     to:translationInputMenuItem.target
                                   from:translationInputMenuItem] &&
      translationInputMenuItem.state == NSControlStateValueOn &&
      [translationInputMenuItem.title hasSuffix:@"开"] &&
      [translationInputMenuItem.badge.stringValue isEqualToString:@"开"];
  BOOL menuToggleOff = [NSApp sendAction:translationInputMenuItem.action
                                      to:translationInputMenuItem.target
                                    from:translationInputMenuItem] &&
      translationInputMenuItem.state == NSControlStateValueOff &&
      [translationInputMenuItem.title hasSuffix:@"关"] &&
      [translationInputMenuItem.badge.stringValue isEqualToString:@"关"];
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
      [NSDate dateWithTimeIntervalSinceNow:1.5];
  // The final animation frame already contains the translated text, but
  // committing it happens on a subsequent main-actor turn. Wait for the
  // actual commit so the next shortcut cannot cancel a still-running task.
  while ((![inlineTranslationClient.documentText isEqualToString:@"test"] ||
          inlineTranslationClient.insertTextCallCount == 0 ||
          inlineTranslationClient.markedText.length > 0) &&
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
      [NSDate dateWithTimeIntervalSinceNow:1.5];
  while ((![directInlineTranslationClient.documentText
               isEqualToString:@"test"] ||
          directInlineTranslationClient.insertTextCallCount == 0 ||
          directInlineTranslationClient.markedText.length > 0) &&
         directInlineTranslationDeadline.timeIntervalSinceNow > 0) {
    [[NSRunLoop currentRunLoop]
        runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
  }
  directInlineTranslationReady = directInlineTranslationReady &&
      [directInlineTranslationClient.documentText isEqualToString:@"test"] &&
      directInlineTranslationClient.insertTextCallCount == 1 &&
      directInlineTranslationClient.commandCallCount == 2 &&
      directInlineTranslationClient.markedText.length == 0;
  BOOL syntheticSelectionPassThrough =
      [session aiimeVerifySyntheticSelectionPassThroughWithClient:
          directInlineTranslationClient];

  AIIMEDiagnosticTextClient *japaneseClient =
      [[AIIMEDiagnosticTextClient alloc] init];
  BOOL japaneseReady =
      [session aiimeSelectInputLanguageWithIdentifier:@"ja"
                                                client:japaneseClient] &&
      [session aiimeInputText:@"nihon"
                          key:0
                    modifiers:0
                       client:japaneseClient];
  NSArray<NSString *> *japanesePresentation =
      [session aiimeDiagnosticCandidatePresentation];
  japaneseReady = japaneseReady &&
      [japanesePresentation containsObject:@"日本\t漢字・かな"] &&
      [japanesePresentation containsObject:@"にほん\tひらがな"] &&
      [japaneseClient.markedText isEqualToString:@"日本"];
  NSEvent *japaneseSelectionEvent = AIIMEDiagnosticKeyEvent(@"1", 0);
  japaneseReady = japaneseSelectionEvent != nil &&
      [session aiimeHandleEvent:japaneseSelectionEvent client:japaneseClient] &&
      japaneseReady &&
      [japaneseClient.insertedText isEqualToString:@"日本"];

  AIIMEDiagnosticTextClient *koreanClient =
      [[AIIMEDiagnosticTextClient alloc] init];
  BOOL koreanReady =
      [session aiimeSelectInputLanguageWithIdentifier:@"ko"
                                                client:koreanClient] &&
      [session aiimeInputText:@"dkssudgktpdy"
                          key:0
                    modifiers:0
                       client:koreanClient];
  koreanReady = koreanReady &&
      [[[session aiimeDiagnosticCandidatePresentation] firstObject]
          isEqualToString:@"안녕하세요\t두벌식"] &&
      [koreanClient.markedText isEqualToString:@"안녕하세요"];
  NSEvent *koreanSelectionEvent = AIIMEDiagnosticKeyEvent(@"1", 0);
  koreanReady = koreanSelectionEvent != nil &&
      [session aiimeHandleEvent:koreanSelectionEvent client:koreanClient] &&
      koreanReady &&
      [koreanClient.insertedText isEqualToString:@"안녕하세요"];

  AIIMEDiagnosticTextClient *vietnameseClient =
      [[AIIMEDiagnosticTextClient alloc] init];
  BOOL vietnameseReady =
      [session aiimeSelectInputLanguageWithIdentifier:@"vi"
                                                client:vietnameseClient] &&
      [session aiimeInputText:@"tieengs"
                          key:0
                    modifiers:0
                       client:vietnameseClient];
  vietnameseReady = vietnameseReady &&
      [[[session aiimeDiagnosticCandidatePresentation] firstObject]
          isEqualToString:@"tiếng\tTelex"] &&
      [vietnameseClient.markedText isEqualToString:@"tiếng"];
  NSEvent *vietnameseSelectionEvent = AIIMEDiagnosticKeyEvent(@"1", 0);
  vietnameseReady = vietnameseSelectionEvent != nil &&
      [session aiimeHandleEvent:vietnameseSelectionEvent
                         client:vietnameseClient] &&
      vietnameseReady &&
      [vietnameseClient.insertedText isEqualToString:@"tiếng"];
  BOOL multilingualReady = japaneseReady && koreanReady && vietnameseReady;

  NSArray *preferenceKeys = @[
    translationKey, aiAllowedKey, systemTranslationKey, candidateCountKey,
    tripleSpaceKey, inlineTranslationShortcutKey, translationInteractionModeKey,
    symbolPaletteKey, inputLanguageKey
  ];
  NSArray *previousPreferenceValues = @[
    previousTranslationValue ?: [NSNull null],
    previousAIAllowedValue ?: [NSNull null],
    previousSystemTranslationValue ?: [NSNull null],
    previousCandidateCountValue ?: [NSNull null],
    previousTripleSpaceValue ?: [NSNull null],
    previousInlineTranslationShortcutValue ?: [NSNull null],
    previousTranslationInteractionModeValue ?: [NSNull null],
    previousSymbolPaletteValue ?: [NSNull null],
    previousInputLanguageValue ?: [NSNull null]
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
       !candidateWindowSessionIsolation ||
       !clipboardShortcutsPassThrough || !quickSendReady ||
       !lifecycleReady ||
       !translationReady || !automaticBilingualReady ||
       !fullPageBilingualReady || !bracketPagingReady ||
       !loginTranslationReady || !englishReady || !translationInputReady ||
       !inlineTranslationReady || !directInlineTranslationReady ||
       !syntheticSelectionPassThrough || !symbolPaletteReady ||
       !multilingualReady) &&
      errorMessage != NULL) {
    *errorMessage = [NSString stringWithFormat:
        @"Expected 你好, got %@ (handled=%@, menu=%@, candidateWindowSessionIsolation=%@, clipboard=%@, quickSend=%@, lifecycle=%@, translation=%@, automaticBilingual=%@, fullPageBilingual=%@, bracketPaging=%@, loginTranslation=%@, english=%@, translationInput=%@, inlineTranslation=%@, directInlineTranslation=%@, syntheticSelectionPassThrough=%@, symbolPalette=%@, multilingual=%@)",
        client.insertedText,
        handled ? @"true" : @"false",
        menuReady ? @"true" : @"false",
        candidateWindowSessionIsolation ? @"true" : @"false",
        clipboardShortcutsPassThrough ? @"true" : @"false",
        quickSendReady ? @"true" : @"false",
        lifecycleReady ? @"true" : @"false",
        translationReady ? @"true" : @"false",
        automaticBilingualReady ? @"true" : @"false",
        fullPageBilingualReady ? @"true" : @"false",
        bracketPagingReady ? @"true" : @"false",
        loginTranslationReady ? @"true" : @"false",
        englishReady ? @"true" : @"false",
        translationInputReady ? @"true" : @"false",
        inlineTranslationReady ? @"true" : @"false",
        directInlineTranslationReady ? @"true" : @"false",
        syntheticSelectionPassThrough ? @"true" : @"false",
        symbolPaletteReady ? @"true" : @"false",
        multilingualReady ? @"true" : @"false"];
  }

  [session aiimeDeactivateWithClient:client];
  [vietnameseClient release];
  [koreanClient release];
  [japaneseClient release];
  [literalSymbolClient release];
  [symbolPaletteClient release];
  [directInlineTranslationClient release];
  [inlineTranslationClient release];
  [translationInputClient release];
  [englishClient release];
  [loginClient release];
  [fullPageClient release];
  [translationClient release];
  [quickSendClient release];
  [mixedUnicodeClient release];
  [deactivateCompositionClient release];
  [commitCompositionClient release];
  [secondSession release];
  [session release];
  [client release];
  return handled && committed && menuReady && candidateWindowSessionIsolation &&
      clipboardShortcutsPassThrough &&
      quickSendReady && translationReady && automaticBilingualReady &&
      lifecycleReady &&
      fullPageBilingualReady && bracketPagingReady && loginTranslationReady &&
      englishReady && translationInputReady && inlineTranslationReady &&
      directInlineTranslationReady && syntheticSelectionPassThrough &&
      symbolPaletteReady && multilingualReady;
}
