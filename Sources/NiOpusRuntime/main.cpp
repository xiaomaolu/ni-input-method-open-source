#include <onnxruntime_cxx_api.h>
#include <sentencepiece_processor.h>
#include "httplib.h"
#include "json.hpp"
#include <algorithm>
#include <chrono>
#include <cmath>
#include <memory>
#include <fstream>
#include <iostream>
#include <mutex>
#include <string>
#include <vector>

using json = nlohmann::json;

static json readJson(const std::string &path) {
    std::ifstream file(path);
    if (!file) throw std::runtime_error("Missing model configuration");
    return json::parse(file);
}

class Translator {
    Ort::Env environment{ORT_LOGGING_LEVEL_ERROR, "NiOpus"};
    Ort::SessionOptions options;
    Ort::Session encoder{nullptr}, decoder{nullptr};
    Ort::AllocatorWithDefaultOptions allocator;
    sentencepiece::SentencePieceProcessor sourceTokenizer, targetTokenizer;
    json vocabulary;
    std::vector<std::string> tokens;
    std::vector<std::string> decoderInputNames, decoderOutputNames;
    std::vector<const char *> decoderInputs, decoderOutputs;
    std::mutex inferenceMutex;

public:
    explicit Translator(const std::string &root) {
        options.SetIntraOpNumThreads(4);
        options.SetInterOpNumThreads(1);
        options.SetGraphOptimizationLevel(GraphOptimizationLevel::ORT_ENABLE_ALL);
        encoder = Ort::Session(environment, (root + "/encoder_model_quantized.onnx").c_str(), options);
        decoder = Ort::Session(environment, (root + "/decoder_model_merged_quantized.onnx").c_str(), options);
        if (!sourceTokenizer.Load(root + "/source.spm").ok() || !targetTokenizer.Load(root + "/target.spm").ok())
            throw std::runtime_error("Unable to load tokenizer");
        vocabulary = readJson(root + "/vocab.json");
        const auto config = readJson(root + "/config.json");
        if (config.at("eos_token_id") != 0 || config.at("decoder_start_token_id") != 65000 ||
            config.at("decoder_layers") != 6 || config.at("vocab_size") != 65001)
            throw std::runtime_error("Unsupported model configuration");
        tokens.resize(65001);
        for (auto entry = vocabulary.begin(); entry != vocabulary.end(); ++entry) {
            const auto index = entry.value().get<size_t>();
            if (index >= tokens.size()) throw std::runtime_error("Invalid vocabulary");
            tokens[index] = entry.key();
        }
        for (size_t i = 0; i < decoder.GetInputCount(); ++i)
            decoderInputNames.emplace_back(decoder.GetInputNameAllocated(i, allocator).get());
        for (size_t i = 0; i < decoder.GetOutputCount(); ++i)
            decoderOutputNames.emplace_back(decoder.GetOutputNameAllocated(i, allocator).get());
        for (const auto &name : decoderInputNames) decoderInputs.push_back(name.c_str());
        for (const auto &name : decoderOutputNames) decoderOutputs.push_back(name.c_str());
    }

    std::string translate(const std::string &source, const std::function<bool()> &cancelled) {
        std::unique_lock<std::mutex> lock(inferenceMutex);
        const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(12);
        std::vector<std::string> pieces;
        if (!sourceTokenizer.Encode(source, &pieces).ok() || pieces.empty() || pieces.size() >= 256)
            throw std::runtime_error("Invalid source length");
        std::vector<int64_t> ids;
        for (const auto &piece : pieces) ids.push_back(vocabulary.value(piece, int64_t(1)));
        ids.push_back(0);
        std::vector<int64_t> mask(ids.size(), 1);
        const int64_t sourceShape[] = {1, static_cast<int64_t>(ids.size())};
        auto memory = Ort::MemoryInfo::CreateCpu(OrtArenaAllocator, OrtMemTypeDefault);
        std::vector<Ort::Value> encoderValues;
        encoderValues.push_back(Ort::Value::CreateTensor<int64_t>(memory, ids.data(), ids.size(), sourceShape, 2));
        encoderValues.push_back(Ort::Value::CreateTensor<int64_t>(memory, mask.data(), mask.size(), sourceShape, 2));
        const char *encoderNames[] = {"input_ids", "attention_mask"};
        const char *encoderOutput[] = {"last_hidden_state"};
        auto hidden = encoder.Run(Ort::RunOptions{nullptr}, encoderNames, encoderValues.data(), 2, encoderOutput, 1);
        auto hiddenShape = hidden[0].GetTensorTypeAndShapeInfo().GetShape();
        auto hiddenCount = hidden[0].GetTensorTypeAndShapeInfo().GetElementCount();
        std::vector<Ort::Value> cache;
        const int64_t emptyShape[] = {1, 8, 0, 64};
        for (int i = 0; i < 24; ++i)
            cache.push_back(Ort::Value::CreateTensor<float>(allocator, emptyShape, 4));
        struct Beam {
            std::vector<int64_t> history;
            double score;
            int64_t nextToken;
            std::shared_ptr<std::vector<Ort::Value>> cache;
        };
        const size_t beamWidth = 6;
        auto initialCache = std::make_shared<std::vector<Ort::Value>>(std::move(cache));
        std::shared_ptr<std::vector<Ort::Value>> crossCache;
        std::vector<Beam> beams = {{{}, 0, 65000, initialCache}};
        std::vector<Beam> completed;
        const int64_t oneShape[] = {1, 1}, boolShape[] = {1};
        auto normalizedScore = [](const Beam &beam) {
            return beam.score / static_cast<double>(std::max(size_t(1), beam.history.size()));
        };
        bool finished = false;
        for (size_t step = 0; step < 256; ++step) {
            std::vector<Beam> successors;
            for (auto &beam : beams) {
                if (cancelled() || std::chrono::steady_clock::now() > deadline)
                    throw std::runtime_error("Translation cancelled or timed out");
                bool useCache = step > 0;
                std::vector<Ort::Value> input;
                input.push_back(Ort::Value::CreateTensor<int64_t>(memory, mask.data(), mask.size(), sourceShape, 2));
                input.push_back(Ort::Value::CreateTensor<int64_t>(memory, &beam.nextToken, 1, oneShape, 2));
                input.push_back(Ort::Value::CreateTensor<float>(memory, hidden[0].GetTensorMutableData<float>(), hiddenCount,
                    hiddenShape.data(), hiddenShape.size()));
                for (auto &value : *beam.cache) {
                    auto shape = value.GetTensorTypeAndShapeInfo().GetShape();
                    input.push_back(Ort::Value::CreateTensor<float>(memory, value.GetTensorMutableData<float>(),
                        value.GetTensorTypeAndShapeInfo().GetElementCount(), shape.data(), shape.size()));
                }
                input.push_back(Ort::Value::CreateTensor<bool>(memory, &useCache, 1, boolShape, 1));
                auto output = decoder.Run(Ort::RunOptions{nullptr}, decoderInputs.data(), input.data(), input.size(),
                    decoderOutputs.data(), decoderOutputs.size());
                const auto *logits = output[0].GetTensorData<float>();
                const float maximum = *std::max_element(logits, logits + 65000);
                double denominator = 0;
                for (size_t i = 0; i < 65000; ++i) denominator += std::exp(logits[i] - maximum);
                const double logNormalizer = maximum + std::log(denominator);
                std::vector<int64_t> best(65000);
                for (size_t i = 0; i < best.size(); ++i) best[i] = i;
                std::partial_sort(best.begin(), best.begin() + beamWidth, best.end(),
                    [&](int64_t left, int64_t right) { return logits[left] > logits[right]; });
                auto nextCache = std::make_shared<std::vector<Ort::Value>>();
                for (size_t i = 0; i < 24; ++i) {
                    if (useCache && i % 4 >= 2) {
                        auto &value = crossCache->at(i);
                        auto shape = value.GetTensorTypeAndShapeInfo().GetShape();
                        nextCache->push_back(Ort::Value::CreateTensor<float>(memory, value.GetTensorMutableData<float>(),
                            value.GetTensorTypeAndShapeInfo().GetElementCount(), shape.data(), shape.size()));
                    } else {
                        nextCache->push_back(std::move(output[i + 1]));
                    }
                }
                if (!useCache) crossCache = nextCache;
                for (size_t rank = 0; rank < beamWidth; ++rank) {
                    const int64_t token = best[rank];
                    Beam candidate{beam.history, beam.score + logits[token] - logNormalizer, token, nextCache};
                    candidate.history.push_back(token);
                    if (token == 0) completed.push_back(std::move(candidate));
                    else successors.push_back(std::move(candidate));
                }
            }
            if (successors.empty()) { finished = true; break; }
            std::sort(successors.begin(), successors.end(), [](const Beam &a, const Beam &b) { return a.score > b.score; });
            if (successors.size() > beamWidth) successors.resize(beamWidth);
            beams = std::move(successors);
            std::sort(completed.begin(), completed.end(), [&](const Beam &a, const Beam &b) {
                return normalizedScore(a) > normalizedScore(b);
            });
            if (completed.size() >= beamWidth) {
                completed.resize(beamWidth);
                if (normalizedScore(completed.back()) >= normalizedScore(beams.front())) { finished = true; break; }
            }
        }
        if (!finished || completed.empty()) throw std::runtime_error("Translation exceeded output limit");
        const auto best = std::max_element(completed.begin(), completed.end(), [&](const Beam &a, const Beam &b) {
            return normalizedScore(a) < normalizedScore(b);
        });
        std::vector<std::string> outputPieces;
        for (const auto token : best->history) {
            if (token != 0) outputPieces.push_back(tokens.at(token));
        }
        std::string result;
        if (!targetTokenizer.Decode(outputPieces, &result).ok() || result.empty())
            throw std::runtime_error("Empty translation");
        return result;
    }
};

int main(int argc, char **argv) {
    if (argc != 4) return 64;
    try {
        Translator translator(argv[1]);
        const std::string token = argv[3];
        httplib::Server server;
        server.set_payload_max_length(16 * 1024);
        server.set_read_timeout(5);
        server.set_write_timeout(5);
        server.new_task_queue = [] { return new httplib::ThreadPool(2, 2); };
        server.set_pre_routing_handler([&](const httplib::Request &request, httplib::Response &response) {
            if (request.get_header_value("Authorization") == "Bearer " + token)
                return httplib::Server::HandlerResponse::Unhandled;
            response.status = 401;
            response.set_content(R"({"error":{"message":"Unauthorized"}})", "application/json");
            return httplib::Server::HandlerResponse::Handled;
        });
        server.Get("/v1/models", [](const httplib::Request &, httplib::Response &response) {
            response.set_content(R"({"data":[{"id":"opus-zh-en-int8"}]})", "application/json");
        });
        server.Post("/v1/chat/completions", [&](const httplib::Request &request, httplib::Response &response) {
            try {
                auto body = json::parse(request.body);
                const std::string source = body.at("messages").back().at("content");
                if (source.empty() || source.size() > 2048) throw std::runtime_error("Invalid input");
                const auto result = translator.translate(source, request.is_connection_closed);
                if (body.value("stream", false)) {
                    json chunk = {{"choices", json::array({{{"delta", {{"content", result}}}, {"finish_reason", "stop"}}})}};
                    response.set_content("data: " + chunk.dump() + "\n\ndata: [DONE]\n\n", "text/event-stream");
                } else {
                    json value = {{"choices", json::array({{{"message", {{"role", "assistant"}, {"content", result}}}, {"finish_reason", "stop"}}})}};
                    response.set_content(value.dump(), "application/json");
                }
            } catch (const std::exception &) {
                response.status = 422;
                response.set_content(R"({"error":{"message":"Unable to translate this text"}})", "application/json");
            }
        });
        if (!server.listen("127.0.0.1", std::stoi(argv[2]))) return 70;
    } catch (const std::exception &error) {
        std::cerr << "OPUS runtime initialization failed: " << error.what() << '\n';
        return 70;
    }
}
