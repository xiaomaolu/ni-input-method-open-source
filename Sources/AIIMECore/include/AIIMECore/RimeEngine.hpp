#pragma once

#include <memory>
#include <optional>
#include <string>
#include <vector>

namespace aiime {

struct RimeResult {
  bool handled = false;
  std::string preedit;
  std::vector<std::string> candidates;
  std::optional<std::string> commit;
  int highlighted_candidate_index = -1;
};

class RimeEngine {
 public:
  RimeEngine(std::string shared_data_path, std::string user_data_path,
             std::string schema_identifier = "aiime_pinyin");
  ~RimeEngine();

  RimeEngine(const RimeEngine&) = delete;
  RimeEngine& operator=(const RimeEngine&) = delete;

  bool ready() const;
  const std::string& error_message() const;
  std::string version() const;
  bool SelectSchema(const std::string& schema_identifier);
  void SetCandidatePageSize(int page_size);
  RimeResult ProcessKey(int keycode, int modifiers);
  RimeResult ChangeCandidatePage(bool backward);
  RimeResult MoveCandidateHighlight(int delta);
  RimeResult SelectVisibleCandidate(int index);
  RimeResult SelectHighlightedCandidate();
  std::string WordSuggestion() const;
  std::vector<std::string> MixedSuggestions(const std::string& preedit);
  bool FirstPage() const;
  std::string RawInput() const;
  void Clear();

 private:
  struct Implementation;
  std::unique_ptr<Implementation> implementation_;
};

}  // namespace aiime
