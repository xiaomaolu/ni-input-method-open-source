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
  std::unique_ptr<aiime::RimeEngine> _engine;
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

- (NSString *)rawInput {
  return _engine ? ToNSString(_engine->RawInput()) : @"";
}

- (BOOL)selectSchemaIdentifier:(NSString *)schemaIdentifier {
  return _engine && _engine->SelectSchema(
      schemaIdentifier.UTF8String ?: "");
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

- (void)clear {
  if (_engine) {
    _engine->Clear();
  }
}

@end
