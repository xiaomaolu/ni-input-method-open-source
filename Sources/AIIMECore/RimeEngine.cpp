#include "AIIMECore/RimeEngine.hpp"

#include "WordCorrection.hpp"
#include "MixedReadings.hpp"
#include <filesystem>
#include <algorithm>
#include <mutex>
#include <utility>

#include <rime_api.h>

void rime_require_module_octagram();

namespace aiime {
namespace {

class RimeRuntime {
 public:
  static RimeRuntime& Shared(const std::string& shared_data_path,
                             const std::string& user_data_path) {
    static RimeRuntime runtime(shared_data_path, user_data_path);
    return runtime;
  }

  RimeRuntime(const RimeRuntime&) = delete;
  RimeRuntime& operator=(const RimeRuntime&) = delete;

  ~RimeRuntime() {
    if (initialized_) {
      if (shadow_) api_->destroy_session(shadow_);
      api_->finalize();
    }
  }

  RimeApi* api() const { return api_; }
  bool ready() const { return initialized_; }
  const std::string& error_message() const { return error_message_; }
  const WordCorrection& corrections() const { return *corrections_; }
  RimeSessionId shadow() const { return shadow_; }
  const MixedReadings& readings() const { return *readings_; }
  std::mutex& mutex() { return mutex_; }

 private:
  RimeRuntime(std::string shared_data_path, std::string user_data_path)
      : shared_data_path_(std::move(shared_data_path)),
        user_data_path_(std::move(user_data_path)),
        api_(rime_get_api()) {
    std::error_code filesystem_error;
    std::filesystem::create_directories(user_data_path_, filesystem_error);
    if (filesystem_error) {
      error_message_ = "Unable to create Rime user data directory: " +
                       filesystem_error.message();
      return;
    }

    if (api_ == nullptr) {
      error_message_ = "librime did not return an API table";
      return;
    }

    RIME_STRUCT(RimeTraits, traits);
    traits.shared_data_dir = shared_data_path_.c_str();
    traits.user_data_dir = user_data_path_.c_str();
    traits.distribution_name = "Ni输入法";
    traits.distribution_code_name = "aiime";
    traits.distribution_version = "0.3.20";
    traits.app_name = "rime.aiime";
    // Preset-vocabulary expansion skips entries whose rare characters are not
    // present in the compact base dictionary. They are harmless but can emit
    // thousands of warnings on first deployment, so retain real errors only.
    traits.min_log_level = 2;
    traits.log_dir = "";

    rime_require_module_octagram();
    const char* modules[] = {"default", "octagram", nullptr};
    traits.modules = modules;
    api_->setup(&traits);
    api_->initialize(&traits);
    api_->start_maintenance(True);
    api_->join_maintenance_thread();
    readings_ = std::make_unique<MixedReadings>(shared_data_path_);
    corrections_ = std::make_unique<WordCorrection>(shared_data_path_);
    // Prepare the read-only decoder once, before the interactive session selects
    // the user's schema. Reuse it under the runtime mutex across clients.
    if (RIME_API_AVAILABLE(api_,set_input)) {
      shadow_ = api_->create_session();
      if (shadow_ && !api_->select_schema(shadow_, "aiime_mixed_context")) {
        api_->destroy_session(shadow_); shadow_ = 0;
      }
    }
    initialized_ = true;
  }

  std::string shared_data_path_;
  std::string user_data_path_;
  RimeApi* api_ = nullptr;
  RimeSessionId shadow_ = 0;
  bool initialized_ = false;
  std::string error_message_;
  std::mutex mutex_;
  std::unique_ptr<MixedReadings> readings_;
  std::unique_ptr<WordCorrection> corrections_;
};

std::string CopyCString(const char* value) {
  return value == nullptr ? std::string() : std::string(value);
}

}  // namespace

struct RimeEngine::Implementation {
  explicit Implementation(std::string shared_data_path,
                          std::string user_data_path,
                          std::string schema_identifier)
      : runtime(RimeRuntime::Shared(shared_data_path, user_data_path)) {
    if (!runtime.ready()) {
      error_message = runtime.error_message();
      return;
    }

    std::lock_guard<std::mutex> lock(runtime.mutex());
    session_id = runtime.api()->create_session();
    if (session_id == 0) {
      error_message = "Unable to create a Rime session";
      return;
    }
    if (!runtime.api()->select_schema(session_id, schema_identifier.c_str())) {
      error_message = "Unable to select the requested Ni Pinyin schema: " +
                      schema_identifier;
      runtime.api()->destroy_session(session_id);
      session_id = 0;
    } else {
      active_schema_identifier = std::move(schema_identifier);
    }
  }

  ~Implementation() {
    if (session_id != 0 && runtime.ready()) {
      std::lock_guard<std::mutex> lock(runtime.mutex());
      runtime.api()->destroy_session(session_id);
    }
  }

  std::vector<std::string> CandidatesFrom(size_t start, int limit) {
    std::vector<std::string> candidates;
    if (limit <= 0 ||
        !RIME_API_AVAILABLE(runtime.api(), candidate_list_from_index) ||
        !RIME_API_AVAILABLE(runtime.api(), candidate_list_next) ||
        !RIME_API_AVAILABLE(runtime.api(), candidate_list_end)) {
      return candidates;
    }

    RimeCandidateListIterator iterator = {};
    if (!runtime.api()->candidate_list_from_index(
            session_id, &iterator, static_cast<int>(start))) {
      return candidates;
    }
    while (static_cast<int>(candidates.size()) < limit &&
           runtime.api()->candidate_list_next(&iterator)) {
      candidates.push_back(CopyCString(iterator.candidate.text));
    }
    runtime.api()->candidate_list_end(&iterator);
    return candidates;
  }

  int AbsoluteHighlightedIndex() {
    RIME_STRUCT(RimeContext, context);
    if (!runtime.api()->get_context(session_id, &context)) {
      return static_cast<int>(candidate_offset);
    }
    const int absolute_index =
        context.menu.page_no * context.menu.page_size +
        context.menu.highlighted_candidate_index;
    runtime.api()->free_context(&context);
    return std::max(absolute_index, 0);
  }

  bool Highlight(size_t absolute_index) {
    if (!RIME_API_AVAILABLE(runtime.api(), highlight_candidate)) {
      return false;
    }
    return runtime.api()->highlight_candidate(session_id, absolute_index);
  }

  RimeResult Snapshot(bool handled) {
    RimeResult result;
    result.handled = handled;

    RIME_STRUCT(RimeCommit, commit);
    if (runtime.api()->get_commit(session_id, &commit)) {
      result.commit = CopyCString(commit.text);
      runtime.api()->free_commit(&commit);
      candidate_offset = 0;
    }

    RIME_STRUCT(RimeContext, context);
    if (runtime.api()->get_context(session_id, &context)) {
      result.preedit = CopyCString(context.composition.preedit);
      const int absolute_highlight =
          context.menu.page_no * context.menu.page_size +
          context.menu.highlighted_candidate_index;
      runtime.api()->free_context(&context);

      result.candidates = CandidatesFrom(candidate_offset, page_size);
      const int relative_highlight =
          absolute_highlight - static_cast<int>(candidate_offset);
      result.highlighted_candidate_index =
          relative_highlight >= 0 &&
                  relative_highlight < static_cast<int>(result.candidates.size())
              ? relative_highlight
              : (result.candidates.empty() ? -1 : 0);
    }
    return result;
  }

  RimeRuntime& runtime;
  RimeSessionId session_id = 0;
  std::string error_message;
  int page_size = 5;
  size_t candidate_offset = 0;
  std::string active_schema_identifier;
  std::string last_mixed;
  std::vector<std::string> mixed_results;
  std::string last_correction_input, last_correction;
};

RimeEngine::RimeEngine(std::string shared_data_path,
                       std::string user_data_path,
                       std::string schema_identifier)
    : implementation_(std::make_unique<Implementation>(
          std::move(shared_data_path), std::move(user_data_path),
          std::move(schema_identifier))) {}

RimeEngine::~RimeEngine() = default;

bool RimeEngine::ready() const {
  return implementation_->session_id != 0;
}

const std::string& RimeEngine::error_message() const {
  return implementation_->error_message;
}

std::string RimeEngine::version() const {
  if (!implementation_->runtime.ready()) {
    return {};
  }
  return CopyCString(implementation_->runtime.api()->get_version());
}

bool RimeEngine::SelectSchema(const std::string& schema_identifier) {
  if (!ready() || schema_identifier.empty()) {
    return false;
  }
  std::lock_guard<std::mutex> lock(implementation_->runtime.mutex());
  if (implementation_->active_schema_identifier == schema_identifier) {
    return true;
  }
  if (!implementation_->runtime.api()->select_schema(
          implementation_->session_id, schema_identifier.c_str())) {
    return false;
  }
  implementation_->active_schema_identifier = schema_identifier;
  implementation_->candidate_offset = 0;
  return true;
}

void RimeEngine::SetCandidatePageSize(int page_size) {
  if (!ready()) {
    return;
  }
  std::lock_guard<std::mutex> lock(implementation_->runtime.mutex());
  const int clamped_size = std::clamp(page_size, 3, 36);
  if (clamped_size != implementation_->page_size) {
    implementation_->page_size = clamped_size;
    implementation_->candidate_offset = 0;
    implementation_->Highlight(0);
  }
}

RimeResult RimeEngine::ProcessKey(int keycode, int modifiers) {
  if (!ready()) {
    return {};
  }
  std::lock_guard<std::mutex> lock(implementation_->runtime.mutex());
  implementation_->candidate_offset = 0;
  const bool handled = implementation_->runtime.api()->process_key(
      implementation_->session_id, keycode, modifiers);
  return implementation_->Snapshot(handled);
}

RimeResult RimeEngine::ChangeCandidatePage(bool backward) {
  if (!ready()) {
    return {};
  }
  std::lock_guard<std::mutex> lock(implementation_->runtime.mutex());
  auto& state = *implementation_;
  if (state.CandidatesFrom(state.candidate_offset, 1).empty()) {
    return state.Snapshot(false);
  }

  if (backward) {
    if (state.candidate_offset > 0) {
      state.candidate_offset =
          state.candidate_offset > static_cast<size_t>(state.page_size)
              ? state.candidate_offset - state.page_size
              : 0;
    }
  } else {
    const size_t next_offset = state.candidate_offset + state.page_size;
    if (!state.CandidatesFrom(next_offset, 1).empty()) {
      state.candidate_offset = next_offset;
    }
  }
  state.Highlight(state.candidate_offset);
  return state.Snapshot(true);
}

RimeResult RimeEngine::MoveCandidateHighlight(int delta) {
  if (!ready()) {
    return {};
  }
  std::lock_guard<std::mutex> lock(implementation_->runtime.mutex());
  auto& state = *implementation_;
  auto visible = state.CandidatesFrom(
      state.candidate_offset, state.page_size);
  if (visible.empty()) {
    return state.Snapshot(false);
  }

  const int absolute_highlight = state.AbsoluteHighlightedIndex();
  int relative_highlight =
      absolute_highlight - static_cast<int>(state.candidate_offset);
  if (relative_highlight < 0 ||
      relative_highlight >= static_cast<int>(visible.size())) {
    relative_highlight = 0;
  }

  if (delta > 0) {
    if (relative_highlight + 1 < static_cast<int>(visible.size())) {
      ++relative_highlight;
    } else {
      const size_t next_offset = state.candidate_offset + state.page_size;
      if (!state.CandidatesFrom(next_offset, 1).empty()) {
        state.candidate_offset = next_offset;
        relative_highlight = 0;
      }
    }
  } else if (delta < 0) {
    if (relative_highlight > 0) {
      --relative_highlight;
    } else if (state.candidate_offset > 0) {
      state.candidate_offset =
          state.candidate_offset > static_cast<size_t>(state.page_size)
              ? state.candidate_offset - state.page_size
              : 0;
      visible = state.CandidatesFrom(
          state.candidate_offset, state.page_size);
      relative_highlight = std::max(
          static_cast<int>(visible.size()) - 1, 0);
    }
  }

  state.Highlight(state.candidate_offset + relative_highlight);
  return state.Snapshot(true);
}

RimeResult RimeEngine::SelectVisibleCandidate(int index) {
  if (!ready()) {
    return {};
  }
  std::lock_guard<std::mutex> lock(implementation_->runtime.mutex());
  auto& state = *implementation_;
  const auto visible = state.CandidatesFrom(
      state.candidate_offset, state.page_size);
  if (visible.empty()) {
    return state.Snapshot(false);
  }
  if (index < 0 || index >= static_cast<int>(visible.size())) {
    return state.Snapshot(true);
  }
  const bool handled = state.runtime.api()->select_candidate(
      state.session_id, state.candidate_offset + index);
  // Selecting a one-syllable candidate can advance Rime to the next segment
  // without producing a commit yet. That segment is a new candidate context
  // and must start on page one instead of inheriting this segment's offset.
  if (handled) {
    state.candidate_offset = 0;
  }
  return state.Snapshot(handled);
}

RimeResult RimeEngine::SelectHighlightedCandidate() {
  if (!ready()) {
    return {};
  }
  std::lock_guard<std::mutex> lock(implementation_->runtime.mutex());
  auto& state = *implementation_;
  const auto visible = state.CandidatesFrom(
      state.candidate_offset, state.page_size);
  if (visible.empty()) {
    return state.Snapshot(false);
  }
  int relative_highlight = state.AbsoluteHighlightedIndex() -
      static_cast<int>(state.candidate_offset);
  if (relative_highlight < 0 ||
      relative_highlight >= static_cast<int>(visible.size())) {
    relative_highlight = 0;
  }
  const bool handled = state.runtime.api()->select_candidate(
      state.session_id, state.candidate_offset + relative_highlight);
  if (handled) {
    state.candidate_offset = 0;
  }
  return state.Snapshot(handled);
}

std::string RimeEngine::WordSuggestion() const {
  if (!ready() || implementation_->candidate_offset != 0) return {};
  const auto& schema = implementation_->active_schema_identifier;
  if (schema != "aiime_pinyin" && schema != "aiime_pinyin_broad" &&
      !(schema.rfind("aiime_pinyin_",0) == 0 && schema.size() >= 3 &&
        schema.compare(schema.size()-3, 3, "_t1") == 0)) return {};
  auto raw = RawInput();
  if (implementation_->last_correction_input != raw) {
    implementation_->last_correction = implementation_->runtime.corrections().suggest(raw);
    implementation_->last_correction_input = std::move(raw);
  }
  return implementation_->last_correction;
}

std::vector<std::string> RimeEngine::MixedSuggestions(const std::string& preedit) {
  auto& st=*implementation_;
  std::lock_guard<std::mutex> lock(st.runtime.mutex());
  if (!ready() || st.candidate_offset || st.active_schema_identifier.find("aiime_pinyin")!=0) return {};
  if (preedit==st.last_mixed) return st.mixed_results;
  st.last_mixed=preedit;
  auto& out=st.mixed_results; out.clear();
  if (preedit.size()>100) return {};
  std::vector<std::string> parts;
  std::string part, anchored;
  bool abbreviated=false, full=false;
  auto flush=[&]{
    if(part.empty()) return;
    bool initial=(part.size()==1 && part.find_first_of("bpmfdtnlgkhjqxrzcsyw")!=std::string::npos)
                 || part=="zh" || part=="sh" || part=="ch";
    abbreviated|=initial; full|=!initial && part.size()>=2;
    if(!anchored.empty()) anchored+="'";
    anchored+=part; parts.push_back(part); part.clear();
  };
  for(char c:preedit) {
    if(c==' ' || c==39) flush();
    else if(c>='a' && c<='z') part+=c;
    else return {};
  }
  flush();
  if (!abbreviated || !full || parts.size()<5 || parts.size()>24) return {};
  auto api=st.runtime.api();
  const auto shadow=st.runtime.shadow();
  if(!shadow) return {};
  auto probe=[&](const std::string& input) {
    if (!api->set_input(shadow,input.c_str())) return;
    RimeCandidateListIterator it={};
    if(!api->candidate_list_from_index(shadow,&it,0)) return;
    for(int i=0;i<3 && api->candidate_list_next(&it);++i) {
      std::string text=CopyCString(it.candidate.text);
      if(text.size()==3*parts.size() && std::find(out.begin(),out.end(),text)==out.end()) out.push_back(text);
    }
    api->candidate_list_end(&it);
  };
  auto paths=st.runtime.readings().paths(parts);
  probe(paths.primary);
  if (!paths.alternate.empty() && paths.alternate != paths.primary) {
    auto before=out.size();
    probe(paths.alternate);
    // Retain the established first reading and expose the first distinct alternative.
    if (before>1 && out.size()>before)
      std::rotate(out.begin()+1,out.begin()+before,out.begin()+before+1);
  }
  if(paths.primary!=anchored && paths.alternate!=anchored) probe(anchored);
  return out;
}

bool RimeEngine::FirstPage() const {
  std::lock_guard<std::mutex> lock(implementation_->runtime.mutex());
  return ready() && implementation_->candidate_offset == 0;
}

std::string RimeEngine::RawInput() const {
  if (!ready()) {
    return {};
  }
  std::lock_guard<std::mutex> lock(implementation_->runtime.mutex());
  const char* input = implementation_->runtime.api()->get_input(
      implementation_->session_id);
  return input == nullptr ? std::string() : std::string(input);
}

void RimeEngine::Clear() {
  if (!ready()) {
    return;
  }
  std::lock_guard<std::mutex> lock(implementation_->runtime.mutex());
  implementation_->runtime.api()->clear_composition(
      implementation_->session_id);
  implementation_->candidate_offset = 0;
}

}  // namespace aiime
