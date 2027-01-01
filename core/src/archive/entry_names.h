#pragma once

// Имена, под которыми файлы ложатся в архив.
//
// Упаковываемые файлы бывают из разных папок («Показать подпапки», найденное поиском), и имена у
// них совпадают. Имя записи бралось из имени файла как есть: в ZIP выходили две записи с одним
// именем, в tar и 7z второй файл стирал первый ещё во временной папке. Совпавшее имя получает
// номер — «отчёт (1).pdf», как при копировании в папку.

#include <CoreFoundation/CoreFoundation.h>

#include <algorithm>
#include <filesystem>
#include <functional>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <vector>

namespace fcxl::archive::detail {

/// Имя в том виде, в каком его сравнивает диск Mac: «Отчёт» и «отчёт», «ё» одним знаком и двумя —
/// одно имя. Две такие записи при распаковке легли бы в один файл.
inline auto entry_key(const std::string& name) -> std::string {
    const bool is_ascii = std::all_of(name.begin(), name.end(),
                                      [](const char c) { return static_cast<unsigned char>(c) < 0x80; });
    CFStringRef text = is_ascii ? nullptr
        : CFStringCreateWithBytes(kCFAllocatorDefault, reinterpret_cast<const UInt8*>(name.data()),
                                  static_cast<CFIndex>(name.size()), kCFStringEncodingUTF8, false);
    if (text == nullptr) {   // не UTF-8 — сравнивать остаётся по байтам
        std::string key = name;
        for (char& c : key) {
            if (c >= 'A' && c <= 'Z') c = static_cast<char>(c + ('a' - 'A'));
        }
        return key;
    }
    CFMutableStringRef folded = CFStringCreateMutableCopy(kCFAllocatorDefault, 0, text);
    CFRelease(text);
    CFStringFold(folded, kCFCompareCaseInsensitive, nullptr);
    CFStringNormalize(folded, kCFStringNormalizationFormC);
    const CFRange whole = CFRangeMake(0, CFStringGetLength(folded));
    CFIndex size = 0;
    CFStringGetBytes(folded, whole, kCFStringEncodingUTF8, 0, false, nullptr, 0, &size);
    std::string key(static_cast<std::size_t>(size), '\0');
    CFStringGetBytes(folded, whole, kCFStringEncodingUTF8, 0, false,
                     reinterpret_cast<UInt8*>(key.data()), size, &size);
    CFRelease(folded);
    return key;
}

/// Имена, отданные в одной операции: второму такому же — «имя (1).расширение».
class EntryNames {
public:
    using IsTaken = std::function<bool(const std::string&)>;

    /// @p is_taken — занято ли имя в самом архиве.
    explicit EntryNames(IsTaken is_taken = nullptr) : is_taken_(std::move(is_taken)) {}

    /// Имя, которое кто-то ещё получит сам: номер его обходит.
    void expect(const std::string& name) { expected_.insert(entry_key(name)); }

    auto give(const std::string& name) -> std::string {
        const std::string key = entry_key(name);
        if (given_.insert(key).second) return name;

        const std::filesystem::path path(name);
        std::string stem = path.stem().string();
        std::string extension = path.extension().string();
        // «фото.tar.gz» — «фото (1).tar.gz»: без «.tar» перед «.gz» это уже не тот архив.
        if (const std::filesystem::path inner(stem); inner.has_stem() && entry_key(inner.extension().string()) == ".tar") {
            extension = inner.extension().string() + extension;
            stem = inner.stem().string();
        }
        // С места, где остановились: тысяча одноимённых иначе перебирала бы номера с единицы.
        for (int& number = last_number_[key];;) {
            std::string candidate = stem + " (" + std::to_string(++number) + ")" + extension;
            const std::string candidate_key = entry_key(candidate);
            if (expected_.count(candidate_key) != 0 || given_.count(candidate_key) != 0 ||
                (is_taken_ && is_taken_(candidate))) {
                continue;
            }
            given_.insert(candidate_key);
            return candidate;
        }
    }

private:
    IsTaken is_taken_;
    std::unordered_set<std::string> expected_;
    std::unordered_set<std::string> given_;
    std::unordered_map<std::string, int> last_number_;
};

/// Имя записи для каждого из @p sources, все разные.
inline auto distinct_entry_names(const std::vector<std::string>& sources,
                                 EntryNames::IsTaken is_taken = nullptr) -> std::vector<std::string> {
    std::vector<std::string> names;
    names.reserve(sources.size());
    EntryNames given(std::move(is_taken));
    for (const auto& source : sources) {
        names.push_back(std::filesystem::path(source).filename().string());
        given.expect(names.back());
    }
    for (std::string& name : names) name = given.give(name);
    return names;
}

}  // namespace fcxl::archive::detail
