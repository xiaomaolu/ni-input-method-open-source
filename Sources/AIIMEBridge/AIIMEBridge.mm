#import "AIIMEBridge.h"

#include <memory>
#include <string>

#include "AIIMECore/RimeEngine.hpp"

namespace {

NSString *ToNSString(const std::string& value) {
  return [[NSString alloc] initWithBytes:value.data()
                                  length:value.size()
                                encoding:NSUTF8StringEncoding] ?: @"";
}

}  // namespace

@interface AIIMERimeResult ()

@property(nonatomic, readwrite) BOOL handled;
@property(nonatomic, copy, readwrite) NSString *preedit;
@property(nonatomic, copy, readwrite) NSArray<NSString *> *candidates;
@property(nonatomic, copy, readwrite, nullable) NSString *commitText;
@property(nonatomic, readwrite) NSInteger highlightedCandidateIndex;

@end


@implementation AIIMERimeResult
@end

static AIIMERimeResult *BridgeResult(const aiime::RimeResult& result) {
  AIIMERimeResult *bridgedResult = [[AIIMERimeResult alloc] init];
  bridgedResult.handled = result.handled;
  bridgedResult.preedit = ToNSString(result.preedit);

  NSMutableArray<NSString *> *candidates =
      [NSMutableArray arrayWithCapacity:result.candidates.size()];
  for (const std::string& candidate : result.candidates) {
    [candidates addObject:ToNSString(candidate)];
  }
  bridgedResult.candidates = candidates;
  if (result.commit.has_value()) {
    bridgedResult.commitText = ToNSString(*result.commit);
  }
  bridgedResult.highlightedCandidateIndex =
      result.highlighted_candidate_index;
  return bridgedResult;
}

static AIIMERimeResult *EmptyResult(void) {
  return BridgeResult(aiime::RimeResult());
}


@implementation AIIMERimeSession {
  std::unique_ptr<aiime::RimeEngine> _engine, _probe;
  std::string _shared, _user, _schema;
  NSCache<NSString *, NSArray<NSString *> *> *_hintCache;
}

- (instancetype)initWithSharedDataPath:(NSString *)sharedDataPath
                          userDataPath:(NSString *)userDataPath {
  return [self initWithSharedDataPath:sharedDataPath
                         userDataPath:userDataPath
                     schemaIdentifier:@"aiime_pinyin"];
}

- (instancetype)initWithSharedDataPath:(NSString *)sharedDataPath
                          userDataPath:(NSString *)userDataPath
                      schemaIdentifier:(NSString *)schemaIdentifier {
  self = [super init];
  if (self) {
    _shared = sharedDataPath.UTF8String;
    _user = userDataPath.UTF8String;
    _schema = schemaIdentifier.UTF8String;
    _engine = std::make_unique<aiime::RimeEngine>(
        sharedDataPath.UTF8String ?: "", userDataPath.UTF8String ?: "",
        schemaIdentifier.UTF8String ?: "aiime_pinyin");
  }
  return self;
}

- (BOOL)ready {
  return _engine && _engine->ready();
}

- (NSString *)errorMessage {
  return _engine ? ToNSString(_engine->error_message()) : @"Rime is unavailable";
}

- (NSString *)version {
  return _engine ? ToNSString(_engine->version()) : @"";
}

- (NSString *)wordSuggestion {
  return _engine ? ToNSString(_engine->WordSuggestion()) : @"";
}

- (NSArray<NSString *> *)mixedSuggestions:(NSString *)preedit {
  NSMutableArray *values = [NSMutableArray array];
  if (_engine) for (const auto& text : _engine->MixedSuggestions(preedit.UTF8String ?: "")) [values addObject:ToNSString(text)];
  return values;
}

- (BOOL)firstCandidatePage {
  return _engine && _engine->FirstPage();
}

- (NSString *)rawInput {
  return _engine ? ToNSString(_engine->RawInput()) : @"";
}

- (BOOL)selectSchemaIdentifier:(NSString *)schemaIdentifier {
  if (!_engine || !_engine->SelectSchema(schemaIdentifier.UTF8String)) return NO;
  if (_schema != schemaIdentifier.UTF8String) {
    _schema = schemaIdentifier.UTF8String;
    _probe.reset();
    [_hintCache removeAllObjects];
  }
  return YES;
}

- (AIIMERimeResult *)processKey:(NSInteger)keyCode
                       modifiers:(NSUInteger)modifiers {
  if (!_engine) {
    return EmptyResult();
  }

  return BridgeResult(
      _engine->ProcessKey(static_cast<int>(keyCode),
                          static_cast<int>(modifiers)));
}

- (void)setCandidatePageSize:(NSInteger)pageSize {
  if (_engine) {
    _engine->SetCandidatePageSize(static_cast<int>(pageSize));
  }
}

- (AIIMERimeResult *)changeCandidatePageBackward:(BOOL)backward {
  return _engine
      ? BridgeResult(_engine->ChangeCandidatePage(backward))
      : EmptyResult();
}

- (AIIMERimeResult *)moveCandidateHighlight:(NSInteger)delta {
  return _engine
      ? BridgeResult(_engine->MoveCandidateHighlight(static_cast<int>(delta)))
      : EmptyResult();
}

- (AIIMERimeResult *)selectVisibleCandidateAtIndex:(NSInteger)index {
  return _engine
      ? BridgeResult(_engine->SelectVisibleCandidate(static_cast<int>(index)))
      : EmptyResult();
}

- (AIIMERimeResult *)selectHighlightedCandidate {
  return _engine
      ? BridgeResult(_engine->SelectHighlightedCandidate())
      : EmptyResult();
}

- (NSDictionary<NSString *, NSArray<NSString *> *> *)phraseHintsForPreedit:(NSString *)preedit {
  NSArray<NSString *> *parts = [preedit componentsSeparatedByCharactersInSet:
      [NSCharacterSet characterSetWithCharactersInString:@" '"]];
  if (parts.count < 4 || parts.count > 8 || _schema.find("double_pinyin") != std::string::npos) return @{};
  for (NSString *part in parts) {
    if (!part.length || part.length > 6 || [part rangeOfCharacterFromSet:
        [[NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyz"] invertedSet]].location != NSNotFound) return @{};
  }
  if (!_probe) {
    _probe = std::make_unique<aiime::RimeEngine>(_shared, _user, _schema);
    _probe->SetCandidatePageSize(9);
    _hintCache = [NSCache new];
    _hintCache.countLimit = 128;
  }
  NSMutableDictionary *hints = [NSMutableDictionary dictionary];
  // One balanced split, with the extra syllable on the left. Bound both the
  // number of independent lookups and the local model's prompt size.
  NSUInteger split = (parts.count + 1) / 2;
  for (NSValue *value in @[[NSValue valueWithRange:NSMakeRange(0, split)],
                           [NSValue valueWithRange:NSMakeRange(split, parts.count - split)]]) {
    NSArray *chunk = [parts subarrayWithRange:value.rangeValue];
    NSString *key = [chunk componentsJoinedByString:@" "];
    NSArray *cached = [_hintCache objectForKey:key];
    if (!cached) {
      _probe->Clear();
      aiime::RimeResult result;
      for (char c : std::string([[chunk componentsJoinedByString:@"'"] UTF8String])) result = _probe->ProcessKey(c, 0);
      NSMutableArray *readings = [NSMutableArray array];
      for (const auto &text : result.candidates) {
        NSString *word = ToNSString(text);
        if (word.length == chunk.count && ![readings containsObject:word]) [readings addObject:word];
        if (readings.count == 5) break;
      }
      cached = [readings copy];
      [_hintCache setObject:cached forKey:key];
    }
    if (cached.count) hints[key] = cached;
  }
  return hints;
}

- (void)clear {
  if (_engine) {
    _engine->Clear();
  }
}

@end
