// ntfs_writer.cpp — NTFS write support via libntfs-3g
// Copyright (c) 2026 Totum Commander — GPL-2.0

#include "fcxl/filesystem/ntfs_writer.h"

#include <sys/stat.h>
#include <sys/mount.h>
#include <dirent.h>
#include <fcntl.h>
#include <unistd.h>
#include <cstring>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <filesystem>

// libntfs-3g headers (C)
extern "C" {
#include <ntfs-3g/volume.h>
#include <ntfs-3g/dir.h>
#include <ntfs-3g/attrib.h>
#include <ntfs-3g/inode.h>
#include <ntfs-3g/security.h>
#include <ntfs-3g/logging.h>
#include <ntfs-3g/misc.h>
#include <ntfs-3g/ntfstime.h>
}

namespace fcxl {

namespace fs = std::filesystem;

// ─── Helpers ────────────────────────────────────────────────────────────────

static constexpr size_t COPY_BUFFER_SIZE = 1024 * 1024; // 1 MB

// Note: volume unmount/mount and device chmod are handled by the ObjC bridge
// (FCXLNTFSBridge) which calls osascript for admin privileges.
// C++ layer only does ntfs_mount/ntfs_umount on the raw device.

/// Convert a relative NTFS path to ntfschar (UTF-16LE) name.
/// libntfs-3g uses ntfschar* for file names in most APIs.
static std::vector<ntfschar> to_ntfschar(const std::string& name) {
    std::vector<ntfschar> result;
    // Simple UTF-8 to UTF-16 conversion (handles BMP characters)
    const unsigned char* s = reinterpret_cast<const unsigned char*>(name.c_str());
    size_t len = name.size();
    size_t i = 0;
    while (i < len) {
        uint32_t cp;
        if (s[i] < 0x80) {
            cp = s[i++];
        } else if ((s[i] & 0xE0) == 0xC0) {
            cp = (s[i] & 0x1F) << 6;
            if (i + 1 < len) cp |= (s[i + 1] & 0x3F);
            i += 2;
        } else if ((s[i] & 0xF0) == 0xE0) {
            cp = (s[i] & 0x0F) << 12;
            if (i + 1 < len) cp |= (s[i + 1] & 0x3F) << 6;
            if (i + 2 < len) cp |= (s[i + 2] & 0x3F);
            i += 3;
        } else if ((s[i] & 0xF8) == 0xF0) {
            cp = (s[i] & 0x07) << 18;
            if (i + 1 < len) cp |= (s[i + 1] & 0x3F) << 12;
            if (i + 2 < len) cp |= (s[i + 2] & 0x3F) << 6;
            if (i + 3 < len) cp |= (s[i + 3] & 0x3F);
            i += 4;
            // Surrogate pair
            if (cp > 0xFFFF) {
                cp -= 0x10000;
                result.push_back(static_cast<ntfschar>(0xD800 + (cp >> 10)));
                result.push_back(static_cast<ntfschar>(0xDC00 + (cp & 0x3FF)));
                continue;
            }
        } else {
            i++;
            continue;
        }
        result.push_back(static_cast<ntfschar>(cp));
    }
    return result;
}

/// Convert ntfschar (UTF-16LE) name to UTF-8 std::string.
static std::string from_ntfschar(const ntfschar* name, int name_len) {
    std::string result;
    for (int i = 0; i < name_len; i++) {
        uint32_t cp = static_cast<uint16_t>(le16_to_cpu(name[i]));
        // Handle surrogate pairs
        if (cp >= 0xD800 && cp <= 0xDBFF && i + 1 < name_len) {
            uint32_t low = static_cast<uint16_t>(le16_to_cpu(name[i + 1]));
            if (low >= 0xDC00 && low <= 0xDFFF) {
                cp = 0x10000 + ((cp - 0xD800) << 10) + (low - 0xDC00);
                i++;
            }
        }
        // Encode as UTF-8
        if (cp < 0x80) {
            result += static_cast<char>(cp);
        } else if (cp < 0x800) {
            result += static_cast<char>(0xC0 | (cp >> 6));
            result += static_cast<char>(0x80 | (cp & 0x3F));
        } else if (cp < 0x10000) {
            result += static_cast<char>(0xE0 | (cp >> 12));
            result += static_cast<char>(0x80 | ((cp >> 6) & 0x3F));
            result += static_cast<char>(0x80 | (cp & 0x3F));
        } else {
            result += static_cast<char>(0xF0 | (cp >> 18));
            result += static_cast<char>(0x80 | ((cp >> 12) & 0x3F));
            result += static_cast<char>(0x80 | ((cp >> 6) & 0x3F));
            result += static_cast<char>(0x80 | (cp & 0x3F));
        }
    }
    return result;
}

/// Context for ntfs_readdir filldir callback.
struct ReadDirContext {
    std::vector<std::pair<std::string, MFT_REF>> entries; // name + MFT ref
    std::vector<unsigned> dt_types;                        // NTFS_DT_* type
};

/// filldir callback for ntfs_readdir.
static int readdir_callback(void* dirent, const ntfschar* name, const int name_len,
                            const int name_type, const s64 /*pos*/,
                            const MFT_REF mref, const unsigned dt_type) {
    // Skip DOS 8.3 short names to avoid duplicates
    if (name_type == FILE_NAME_DOS) return 0;

    auto* ctx = static_cast<ReadDirContext*>(dirent);
    std::string utf8_name = from_ntfschar(name, name_len);

    // Skip . and .. entries
    if (utf8_name == "." || utf8_name == "..") return 0;

    ctx->entries.emplace_back(std::move(utf8_name), mref);
    ctx->dt_types.push_back(dt_type);
    return 0;
}

/// Split a path like "/Documents/Sub/file.txt" into components.
static std::vector<std::string> split_path(const std::string& path) {
    std::vector<std::string> parts;
    std::string current;
    for (char c : path) {
        if (c == '/') {
            if (!current.empty()) {
                parts.push_back(current);
                current.clear();
            }
        } else {
            current += c;
        }
    }
    if (!current.empty()) {
        parts.push_back(current);
    }
    return parts;
}

/// Navigate to an inode by following path components from root.
/// Returns the inode (caller must close) or nullptr.
///
/// IMPORTANT: one inode must never be open twice at the same time. Walking a path opens and
/// closes every folder on the way, and a closed inode goes to the library's cache: with the
/// parent folder already held open, the walk leaves the folder's OLD state there, the next
/// operation starts from it and writes it back over the new one. A small folder (its index
/// lives right in the inode) lost the names added in between — the first files of every folder
/// copied to the disk. Hence the order everywhere below: look names up first, open the parent
/// after, and close it before anything else is looked up.
static ntfs_inode* navigate_to_inode(ntfs_volume* vol, const std::string& rel_path) {
    return ntfs_pathname_to_inode(vol, nullptr, rel_path.c_str());
}

enum class NtfsKind { Nothing, File, Directory };

/// What lies under the path. Nothing stays open.
static NtfsKind kind_at(ntfs_volume* vol, const std::string& rel_path) {
    ntfs_inode* ni = navigate_to_inode(vol, rel_path);
    if (ni == nullptr) return NtfsKind::Nothing;
    const bool is_dir = (ni->mrec->flags & MFT_RECORD_IS_DIRECTORY) != 0;
    ntfs_inode_close(ni);
    return is_dir ? NtfsKind::Directory : NtfsKind::File;
}

static std::string parent_of(const std::vector<std::string>& parts) {
    std::string parent;
    for (size_t i = 0; i + 1 < parts.size(); i++) {
        parent += "/" + parts[i];
    }
    return parent;
}

static ntfs_inode* open_directory(ntfs_volume* vol, const std::string& rel_path) {
    return rel_path.empty() ? ntfs_inode_open(vol, FILE_root) : navigate_to_inode(vol, rel_path);
}

/// A free name beside the file, for the copy that is still being written and for the old file
/// while the new one takes its place.
static std::string free_name_in(ntfs_volume* vol, const std::string& parent, const char* kind) {
    for (;;) {
        char tail[32];
        snprintf(tail, sizeof(tail), "%08x", arc4random());
        const std::string path = parent + "/.fcxl-" + kind + "-" + tail;
        if (kind_at(vol, path) == NtfsKind::Nothing) return path;
    }
}

// ─── NtfsWriter ─────────────────────────────────────────────────────────────

NtfsWriter::~NtfsWriter() {
    if (is_open()) {
        close_volume();
    }
}

bool NtfsWriter::is_open() const {
    return session_.vol_handle != nullptr;
}

NtfsResult NtfsWriter::open_volume(const std::string& device_path,
                                   const std::string& mount_point) {
    if (is_open()) {
        return {false, "Volume already open"};
    }

    // Suppress libntfs-3g verbose logging (catastrophic for performance)
    ntfs_log_set_handler(ntfs_log_handler_null);

    // Note: caller (ObjC bridge) must unmount the volume and chmod the device BEFORE calling this.
    session_.was_mounted_by_os = !mount_point.empty();

    // Open via libntfs-3g (read-write)
    ntfs_volume* vol = ntfs_mount(device_path.c_str(), 0);
    if (!vol) {
        return {false, "libntfs-3g failed to open " + device_path + ": " + std::string(strerror(errno))};
    }

    session_.vol_handle = vol;
    session_.device_path = device_path;
    session_.mount_point = mount_point;

    return {true, ""};
}

NtfsResult NtfsWriter::close_volume() {
    if (!is_open()) {
        return {true, ""};
    }

    auto* vol = static_cast<ntfs_volume*>(session_.vol_handle);
    int rc = ntfs_umount(vol, static_cast<BOOL>(0));
    session_.vol_handle = nullptr;

    // Note: caller (ObjC bridge) must restore device permissions and re-mount.
    session_.was_mounted_by_os = false;

    if (rc != 0) {
        return {false, "ntfs_umount failed"};
    }
    return {true, ""};
}

NtfsResult NtfsWriter::ensure_parent_dirs(const std::string& rel_path) {
    auto parts = split_path(rel_path);
    if (parts.size() <= 1) return {true, ""};

    auto* vol = static_cast<ntfs_volume*>(session_.vol_handle);
    std::string current_path;

    // Create each parent directory if it doesn't exist
    for (size_t i = 0; i + 1 < parts.size(); i++) {
        current_path += "/" + parts[i];
        ntfs_inode* ni = navigate_to_inode(vol, current_path);
        if (ni) {
            ntfs_inode_close(ni);
            continue;
        }
        // Need to create this directory
        auto result = mkdir(current_path);
        if (!result.success) return result;
    }
    return {true, ""};
}

NtfsResult NtfsWriter::mkdir(const std::string& rel_path) {
    if (!is_open()) return {false, "Volume not open"};

    auto* vol = static_cast<ntfs_volume*>(session_.vol_handle);

    switch (kind_at(vol, rel_path)) {
        case NtfsKind::Directory: return {true, ""};
        case NtfsKind::File: return {false, "A file with this name already exists: " + rel_path};
        case NtfsKind::Nothing: break;
    }

    // Find parent directory
    auto parts = split_path(rel_path);
    if (parts.empty()) return {false, "Invalid path"};

    std::string parent_path;
    for (size_t i = 0; i + 1 < parts.size(); i++) {
        parent_path += "/" + parts[i];
    }

    ntfs_inode* parent_ni;
    if (parent_path.empty()) {
        parent_ni = ntfs_inode_open(vol, FILE_root);
    } else {
        parent_ni = navigate_to_inode(vol, parent_path);
    }
    if (!parent_ni) {
        return {false, "Parent directory not found: " + parent_path};
    }

    const std::string& dirname = parts.back();
    auto uname = to_ntfschar(dirname);

    ntfs_inode* new_dir = ntfs_create(parent_ni, 0,
                                       uname.data(),
                                       static_cast<u8>(uname.size()),
                                       S_IFDIR);
    ntfs_inode_close(parent_ni);

    if (!new_dir) {
        return {false, "Failed to create directory: " + rel_path + " — " + strerror(errno)};
    }

    ntfs_inode_close(new_dir);
    return {true, ""};
}

NtfsResult NtfsWriter::copy_file(const std::string& src_path,
                                  const std::string& dst_rel_path,
                                  NtfsProgressCallback progress,
                                  NtfsCancelCallback cancel,
                                  bool replace_existing) {
    if (!is_open()) return {false, "Volume not open"};

    const auto parts = split_path(dst_rel_path);
    if (parts.empty()) return {false, "Invalid destination path"};

    auto prep = ensure_parent_dirs(dst_rel_path);
    if (!prep.success) return prep;

    auto* vol = static_cast<ntfs_volume*>(session_.vol_handle);
    const NtfsKind present = kind_at(vol, dst_rel_path);
    if (present == NtfsKind::Directory) {
        // A folder is never taken away for a file: everything in it would go with it.
        return {false, "A folder with this name already exists: " + dst_rel_path};
    }
    if (present == NtfsKind::File && !replace_existing) {
        return {false, "A file with this name already exists: " + dst_rel_path};
    }

    if (present == NtfsKind::Nothing) {
        auto written = write_new_file(src_path, dst_rel_path, progress, cancel);
        // Half a file under the real name looks like a whole one.
        if (!written.success) discard(dst_rel_path);
        return written;
    }

    // Replacing: the new file is written whole beside the old one, and only then takes its name.
    // Cancelled, out of space, unreadable source — the old file is still there, untouched.
    const std::string parent_path = parent_of(parts);
    const std::string staged = free_name_in(vol, parent_path, "new");
    auto written = write_new_file(src_path, staged, progress, cancel);
    if (!written.success) {
        discard(staged);
        return written;
    }
    const std::string aside = free_name_in(vol, parent_path, "old");
    auto moved = rename(dst_rel_path, aside);
    if (!moved.success) {
        discard(staged);
        return moved;
    }
    auto placed = rename(staged, dst_rel_path);
    if (!placed.success) {
        (void)rename(aside, dst_rel_path);
        discard(staged);
        return placed;
    }
    discard(aside);
    return {true, ""};
}

void NtfsWriter::discard(const std::string& rel_path) {
    auto* vol = static_cast<ntfs_volume*>(session_.vol_handle);
    if (kind_at(vol, rel_path) == NtfsKind::File) {
        (void)remove(rel_path);
    }
}

NtfsResult NtfsWriter::write_new_file(const std::string& src_path,
                                       const std::string& dst_rel_path,
                                       const NtfsProgressCallback& progress,
                                       const NtfsCancelCallback& cancel) {
    auto* vol = static_cast<ntfs_volume*>(session_.vol_handle);

    // Open source file
    int src_fd = open(src_path.c_str(), O_RDONLY);
    if (src_fd < 0) {
        return {false, "Cannot open source: " + src_path + " — " + strerror(errno)};
    }

    struct stat st;
    fstat(src_fd, &st);
    int64_t total_bytes = st.st_size;

    const auto parts = split_path(dst_rel_path);
    const std::string parent_path = parent_of(parts);
    const std::string& filename = parts.back();
    auto uname = to_ntfschar(filename);

    ntfs_inode* parent_ni = open_directory(vol, parent_path);
    if (!parent_ni) {
        ::close(src_fd);
        return {false, "Parent directory not found on NTFS: " + parent_path};
    }
    ntfs_inode* file_ni = ntfs_create(parent_ni, 0, uname.data(),
                                      static_cast<u8>(uname.size()), S_IFREG);
    const int create_errno = errno;
    ntfs_inode_close(parent_ni);

    if (!file_ni) {
        ::close(src_fd);
        return {false, "Failed to create file on NTFS: " + filename + " — " + strerror(create_errno)};
    }

    // Open the $DATA attribute for writing
    ntfs_attr* na = ntfs_attr_open(file_ni, AT_DATA, AT_UNNAMED, 0);
    if (!na) {
        ntfs_inode_close(file_ni);
        ::close(src_fd);
        return {false, "Failed to open $DATA attribute for " + filename};
    }

    // Copy data in chunks
    std::vector<char> buffer(COPY_BUFFER_SIZE);
    int64_t bytes_written = 0;
    NtfsResult result{true, ""};

    while (true) {
        if (cancel && cancel()) {
            result = {false, "Cancelled"};
            break;
        }

        ssize_t bytes_read = read(src_fd, buffer.data(), buffer.size());
        if (bytes_read < 0) {
            result = {false, "Read error: " + std::string(strerror(errno))};
            break;
        }
        if (bytes_read == 0) break; // EOF

        // ntfs_attr_pwrite may write fewer bytes than requested — keep writing
        // the rest of this buffer before reading more, or the unwritten tail
        // would be silently dropped and the file truncated/corrupted.
        s64 chunk_off = 0;
        while (chunk_off < bytes_read) {
            s64 written = ntfs_attr_pwrite(na, bytes_written,
                                           bytes_read - chunk_off,
                                           buffer.data() + chunk_off);
            if (written <= 0) {
                result = {false, "NTFS write error at offset " + std::to_string(bytes_written)};
                break;
            }
            chunk_off += written;
            bytes_written += written;
        }
        if (!result.success) break;

        if (progress) {
            progress(bytes_written, total_bytes, src_path);
        }
    }

    ntfs_attr_close(na);
    if (ntfs_inode_close(file_ni) != 0 && result.success) {
        result = {false, "Failed to finish the file on NTFS: " + filename + " — " + strerror(errno)};
    }
    ::close(src_fd);

    return result;
}

NtfsResult NtfsWriter::copy_tree(const std::string& src_dir,
                                  const std::string& dst_rel_dir,
                                  NtfsProgressCallback progress,
                                  NtfsCancelCallback cancel,
                                  bool replace_existing) {
    if (!is_open()) return {false, "Volume not open"};

    TreeCopy copy{progress, cancel, replace_existing, compute_total_bytes(src_dir), 0, {}};
    auto result = copy_folder(src_dir, dst_rel_dir, copy);
    if (!result.success) return result;
    // What could not be read does not stop the rest, but the folder is not copied: said so, and
    // a move keeps its source.
    if (!copy.unreadable.empty()) {
        return {false, "Cannot read: " + copy.unreadable};
    }
    return {true, ""};
}

NtfsResult NtfsWriter::copy_folder(const std::string& src_dir, const std::string& dst_rel_dir,
                                    TreeCopy& copy) {
    auto made = mkdir(dst_rel_dir);
    if (!made.success) return made;

    const auto unreadable = [&copy](const std::string& path) {
        if (copy.unreadable.empty()) copy.unreadable = path;
    };

    // Every step takes an error code: the iterator throws otherwise, and an exception crossing
    // the bridge ends the program with the volume open and unmounted.
    std::error_code ec;
    fs::directory_iterator it(src_dir, ec);
    if (ec) {
        unreadable(src_dir);
        return {true, ""};
    }
    for (const fs::directory_iterator end; it != end;) {
        if (copy.cancel && copy.cancel()) {
            return {false, "Cancelled"};
        }
        const std::string path = it->path().string();
        const std::string ntfs_path = dst_rel_dir + "/" + it->path().filename().string();

        // Symlinks are judged as before — by what they lead to; special files are skipped.
        const bool is_link = it->is_symlink(ec);
        if (it->is_directory(ec)) {
            auto result = is_link ? mkdir(ntfs_path) : copy_folder(path, ntfs_path, copy);
            if (!result.success) return result;
        } else if (it->is_regular_file(ec)) {
            const int64_t file_size = static_cast<int64_t>(it->file_size(ec));
            if (access(path.c_str(), R_OK) != 0) {
                unreadable(path);
            } else {
                const int64_t before = copy.done;
                auto result = copy_file(
                    path, ntfs_path,
                    [&copy, before](int64_t copied, int64_t /*total*/, const std::string& file) {
                        if (copy.progress) copy.progress(before + copied, copy.total, file);
                    },
                    copy.cancel, copy.replace_existing);
                if (!result.success) return result;
            }
            copy.done += file_size;
        }

        it.increment(ec);
        if (ec) {
            unreadable(src_dir);
            break;
        }
    }
    return {true, ""};
}

NtfsResult NtfsWriter::remove(const std::string& rel_path) {
    if (!is_open()) return {false, "Volume not open"};

    auto* vol = static_cast<ntfs_volume*>(session_.vol_handle);

    ntfs_inode* ni = navigate_to_inode(vol, rel_path);
    if (!ni) {
        return {false, "Path not found: " + rel_path};
    }

    // NTFS (like POSIX) refuses to delete a non-empty directory. If this is a
    // directory, recursively clear its contents first, then delete the now-empty
    // directory below. Without this, deleting any folder with files fails with
    // "Directory not empty".
    const bool isDir = (ni->mrec->flags & MFT_RECORD_IS_DIRECTORY) != 0;
    if (isDir) {
        ntfs_inode_close(ni);   // reopened after the children are gone
        std::vector<NtfsFileEntry> children;
        auto lr = list_directory(rel_path, children);
        if (!lr.success) return lr;

        std::string base = rel_path;
        if (!base.empty() && base.back() == '/') base.pop_back();
        for (const auto& child : children) {
            if (child.name == "." || child.name == "..") continue;
            const std::string childPath = base + "/" + child.name;
            auto r = remove(childPath);
            if (!r.success) {
                // A child can be listed under both its long and short (8.3) NTFS
                // name, so a second delete finds it already gone — that's fine.
                // Only a child that is still present counts as a real failure.
                ntfs_inode* check = navigate_to_inode(vol, childPath);
                if (check) { ntfs_inode_close(check); return r; }
            }
        }

        ni = navigate_to_inode(vol, rel_path);
        if (!ni) return {true, ""};   // directory already removed
    }

    // Get parent directory and filename for ntfs_delete
    auto parts = split_path(rel_path);
    if (parts.empty()) {
        ntfs_inode_close(ni);
        return {false, "Invalid path"};
    }

    std::string parent_path;
    for (size_t i = 0; i + 1 < parts.size(); i++) {
        parent_path += "/" + parts[i];
    }

    ntfs_inode* dir_ni;
    if (parent_path.empty()) {
        dir_ni = ntfs_inode_open(vol, FILE_root);
    } else {
        dir_ni = navigate_to_inode(vol, parent_path);
    }
    if (!dir_ni) {
        ntfs_inode_close(ni);
        return {false, "Parent directory not found: " + parent_path};
    }

    auto uname = to_ntfschar(parts.back());
    int rc = ntfs_delete(vol, rel_path.c_str(), ni, dir_ni,
                          uname.data(), static_cast<u8>(uname.size()));
    // IMPORTANT: ntfs_delete() closes BOTH `ni` AND `dir_ni` (see its `out:`
    // label in third_party/ntfs-3g/dir.c — the doc-comment only mentions `ni`,
    // but the implementation closes both, on success and on failure). Closing
    // dir_ni again here was a double-close that corrupted the in-memory inode
    // cache and, on umount, wrote stale directory records back to disk —
    // silently destroying the volume's directory structure.

    if (rc != 0) {
        return {false, "Failed to delete: " + rel_path + " — " + strerror(errno)};
    }

    return {true, ""};
}

NtfsResult NtfsWriter::rename(const std::string& old_rel_path,
                              const std::string& new_rel_path) {
    if (!is_open()) return {false, "Volume not open"};

    auto* vol = static_cast<ntfs_volume*>(session_.vol_handle);

    const auto old_parts = split_path(old_rel_path);
    if (old_parts.empty()) return {false, "Invalid source path"};
    const auto new_parts = split_path(new_rel_path);
    if (new_parts.empty()) return {false, "Invalid destination path"};

    // Two steps, each with its own inodes opened and closed: in the same folder the "old" and the
    // "new" parent are one inode, and holding both wrote one copy of it over the other.

    // 1. The new name for the same file.
    ntfs_inode* ni = navigate_to_inode(vol, old_rel_path);
    if (!ni) {
        return {false, "Source not found: " + old_rel_path};
    }
    ntfs_inode* new_dir = open_directory(vol, parent_of(new_parts));
    if (!new_dir) {
        ntfs_inode_close(ni);
        return {false, "Destination parent directory not found"};
    }
    auto new_uname = to_ntfschar(new_parts.back());
    int rc = ntfs_link(ni, new_dir, new_uname.data(), static_cast<u8>(new_uname.size()));
    const int link_errno = errno;
    ntfs_inode_close(new_dir);
    ntfs_inode_close(ni);
    if (rc != 0) {
        return {false, "Failed to create new link: " + new_rel_path + " — " + strerror(link_errno)};
    }

    // 2. The old one goes.
    ni = navigate_to_inode(vol, old_rel_path);
    if (!ni) {
        return {false, "Source not found: " + old_rel_path};
    }
    ntfs_inode* old_dir = open_directory(vol, parent_of(old_parts));
    if (!old_dir) {
        ntfs_inode_close(ni);
        return {false, "Source parent directory not found"};
    }
    auto old_uname = to_ntfschar(old_parts.back());
    // ntfs_delete() closes BOTH `ni` AND `old_dir` (see remove() above).
    rc = ntfs_delete(vol, old_rel_path.c_str(), ni, old_dir,
                     old_uname.data(), static_cast<u8>(old_uname.size()));
    if (rc != 0) {
        return {false, "Failed to remove old link: " + old_rel_path + " — " + strerror(errno)};
    }

    return {true, ""};
}

NtfsResult NtfsWriter::list_directory(const std::string& rel_path,
                                      std::vector<NtfsFileEntry>& out_entries) {
    if (!is_open()) return {false, "Volume not open"};

    auto* vol = static_cast<ntfs_volume*>(session_.vol_handle);

    // Open directory inode
    ntfs_inode* dir_ni;
    if (rel_path.empty() || rel_path == "/") {
        dir_ni = ntfs_inode_open(vol, FILE_root);
    } else {
        dir_ni = navigate_to_inode(vol, rel_path);
    }
    if (!dir_ni) {
        return {false, "Directory not found: " + rel_path};
    }

    // Collect entries via readdir callback
    ReadDirContext ctx;
    s64 pos = 0;
    int rc = ntfs_readdir(dir_ni, &pos, &ctx, readdir_callback);
    ntfs_inode_close(dir_ni);

    if (rc != 0 && rc != -1) {
        // rc == -1 with errno==0 means end-of-directory (normal)
        if (errno != 0) {
            return {false, "ntfs_readdir failed: " + std::string(strerror(errno))};
        }
    }

    // Now open each inode to get metadata
    out_entries.clear();
    out_entries.reserve(ctx.entries.size());

    for (size_t i = 0; i < ctx.entries.size(); i++) {
        const auto& [name, mref] = ctx.entries[i];
        NtfsFileEntry entry;
        entry.name = name;
        entry.is_directory = (ctx.dt_types[i] == NTFS_DT_DIR);

        // Open inode for metadata
        ntfs_inode* ni = ntfs_inode_open(vol, MREF(mref));
        if (ni) {
            entry.size = ni->data_size;
            entry.is_hidden = (ni->flags & FILE_ATTR_HIDDEN) != 0;

            // Convert NTFS times to Unix timestamps
            struct timespec ts;
            ts = ntfs2timespec(ni->creation_time);
            entry.creation_time = ts.tv_sec;
            ts = ntfs2timespec(ni->last_data_change_time);
            entry.modification_time = ts.tv_sec;

            ntfs_inode_close(ni);
        } else {
            // Fallback: use dt_type, zero size/time
            entry.size = 0;
            entry.creation_time = 0;
            entry.modification_time = 0;
        }

        // Also treat dot-prefixed files as hidden (Unix convention)
        if (!entry.is_hidden && !name.empty() && name[0] == '.') {
            entry.is_hidden = true;
        }

        out_entries.push_back(std::move(entry));
    }

    return {true, ""};
}

NtfsResult NtfsWriter::read_file(const std::string& rel_path,
                                  const std::string& local_dest_path,
                                  NtfsProgressCallback progress,
                                  NtfsCancelCallback cancel) {
    if (!is_open()) return {false, "Volume not open"};

    auto* vol = static_cast<ntfs_volume*>(session_.vol_handle);

    ntfs_inode* ni = navigate_to_inode(vol, rel_path);
    if (!ni) {
        return {false, "File not found on NTFS: " + rel_path};
    }

    int64_t total_bytes = ni->data_size;

    // Open $DATA attribute for reading
    ntfs_attr* na = ntfs_attr_open(ni, AT_DATA, AT_UNNAMED, 0);
    if (!na) {
        ntfs_inode_close(ni);
        return {false, "Failed to open $DATA attribute: " + rel_path};
    }

    // Open local destination file for writing
    int dest_fd = open(local_dest_path.c_str(), O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (dest_fd < 0) {
        ntfs_attr_close(na);
        ntfs_inode_close(ni);
        return {false, "Cannot create local file: " + local_dest_path + " — " + strerror(errno)};
    }

    // Read in chunks
    std::vector<char> buffer(COPY_BUFFER_SIZE);
    int64_t bytes_read_total = 0;
    NtfsResult result{true, ""};

    while (bytes_read_total < total_bytes) {
        if (cancel && cancel()) {
            result = {false, "Cancelled"};
            break;
        }

        s64 buf_size = static_cast<s64>(buffer.size());
        s64 remaining = static_cast<s64>(total_bytes - bytes_read_total);
        s64 to_read = buf_size < remaining ? buf_size : remaining;
        s64 got = ntfs_attr_pread(na, bytes_read_total, to_read, buffer.data());
        if (got <= 0) {
            if (got == 0) break; // EOF
            result = {false, "NTFS read error at offset " + std::to_string(bytes_read_total)};
            break;
        }

        ssize_t written = write(dest_fd, buffer.data(), static_cast<size_t>(got));
        if (written < 0) {
            result = {false, "Local write error: " + std::string(strerror(errno))};
            break;
        }

        bytes_read_total += got;

        if (progress) {
            progress(bytes_read_total, total_bytes, rel_path);
        }
    }

    ::close(dest_fd);
    ntfs_attr_close(na);
    ntfs_inode_close(ni);

    if (!result.success) {
        // Clean up partial file on error
        unlink(local_dest_path.c_str());
    }

    return result;
}

int64_t NtfsWriter::compute_total_bytes(const std::string& local_path) {
    int64_t total = 0;
    std::error_code ec;
    fs::recursive_directory_iterator it(local_path, fs::directory_options::skip_permission_denied, ec);
    for (const fs::recursive_directory_iterator end; !ec && it != end; it.increment(ec)) {
        std::error_code entry_ec;
        if (it->is_regular_file(entry_ec)) {
            const auto size = it->file_size(entry_ec);
            if (!entry_ec) total += static_cast<int64_t>(size);
        }
    }
    return total;
}

// ─── Volume detection ────────────────────────────────────────────────────────

NtfsVolumeInfo detect_ntfs_volume(const std::string& path) {
    NtfsVolumeInfo info;

    struct statfs buf;
    if (statfs(path.c_str(), &buf) != 0) {
        return info;
    }

    info.fs_type = buf.f_fstypename;
    info.mount_point = buf.f_mntonname;
    info.device_path = buf.f_mntfromname;
    info.is_read_only = (buf.f_flags & MNT_RDONLY) != 0;

    return info;
}

} // namespace fcxl
