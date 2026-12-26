#include "fcxl/search/text_regex.h"

#include <unicode/uregex.h>
#include <unicode/utext.h>

#include <cstdint>
#include <utility>

namespace fcxl::search {
namespace {

using Clock = std::chrono::steady_clock;

/// What the engine asks about while it works: is there time left, is the answer still wanted.
struct Watch {
    Clock::time_point deadline;
    const bool* cancelled = nullptr;
    std::uint32_t attempts = 0;

    [[nodiscard]] auto may_go_on() const -> bool {
        return (cancelled == nullptr || !*cancelled) && Clock::now() < deadline;
    }
};

/// Called every few thousand steps of one attempt.
UBool U_CALLCONV on_steps(const void* context, int32_t /*steps*/) {
    return static_cast<const Watch*>(context)->may_go_on() ? 1 : 0;
}

/// Called before an attempt at every next position: on a long line it is the number of attempts
/// that takes the time, each too short for `on_steps` to be asked. The clock is not free, so only
/// some of the calls look at it.
UBool U_CALLCONV on_attempt(const void* context, int64_t /*index*/) {
    auto* watch = static_cast<Watch*>(const_cast<void*>(context));
    return (++watch->attempts & 0x3F) != 0 || watch->may_go_on() ? 1 : 0;
}

struct CloseRegex {
    void operator()(URegularExpression* regex) const { uregex_close(regex); }
};
struct CloseText {
    void operator()(UText* text) const { utext_close(text); }
};

auto open_text(UText* reuse, std::string_view text, UErrorCode& status) -> UText* {
    // ICU refuses a null pointer, which an empty view is free to hold.
    return utext_openUTF8(reuse, text.empty() ? "" : text.data(),
                          static_cast<int64_t>(text.size()), &status);
}

}  // namespace

struct TextRegex::State {
    std::unique_ptr<URegularExpression, CloseRegex> regex;
    std::unique_ptr<UText, CloseText> text;
    std::chrono::milliseconds time_limit{};
    Watch watch;
};

TextRegex::TextRegex(std::unique_ptr<State> state) : state_(std::move(state)) {}
TextRegex::TextRegex(TextRegex&&) noexcept = default;
auto TextRegex::operator=(TextRegex&&) noexcept -> TextRegex& = default;
TextRegex::~TextRegex() = default;

auto TextRegex::compile(std::string_view pattern, bool case_sensitive,
                        std::chrono::milliseconds time_limit) -> std::optional<TextRegex> {
    UErrorCode status = U_ZERO_ERROR;
    std::unique_ptr<UText, CloseText> source(open_text(nullptr, pattern, status));
    if (U_FAILURE(status)) {
        return std::nullopt;
    }
    auto state = std::make_unique<State>();
    state->time_limit = time_limit;
    UParseError where{};
    state->regex.reset(uregex_openUText(
        source.get(), case_sensitive ? 0U : static_cast<uint32_t>(UREGEX_CASE_INSENSITIVE),
        &where, &status));
    if (U_FAILURE(status)) {
        return std::nullopt;
    }
    // The state sits on the heap, so the address stays good when the expression is moved.
    uregex_setMatchCallback(state->regex.get(), on_steps, &state->watch, &status);
    uregex_setFindProgressCallback(state->regex.get(), on_attempt, &state->watch, &status);
    if (U_FAILURE(status)) {
        return std::nullopt;
    }
    return TextRegex(std::move(state));
}

auto TextRegex::find(std::string_view text, const bool* cancelled) -> Answer {
    UErrorCode status = U_ZERO_ERROR;
    UText* opened = open_text(state_->text.get(), text, status);
    if (state_->text == nullptr) {
        state_->text.reset(opened);
    }
    uregex_setUText(state_->regex.get(), state_->text.get(), &status);

    state_->watch.deadline = Clock::now() + state_->time_limit;
    state_->watch.cancelled = cancelled;
    state_->watch.attempts = 0;
    const bool found = uregex_find64(state_->regex.get(), 0, &status) != 0;
    if (U_FAILURE(status)) {
        // Out of time, stopped, or out of room for backtracking: in every case the text was not
        // looked through to the end.
        return {Outcome::GaveUp, 0};
    }
    if (!found) {
        return {};
    }
    const int64_t start = uregex_start64(state_->regex.get(), 0, &status);
    return {Outcome::Found, U_FAILURE(status) ? 0 : static_cast<std::size_t>(start)};
}

}  // namespace fcxl::search
