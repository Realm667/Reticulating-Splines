// RS portable updates only own program files and shipped replacement packs.
package main

import (
	"archive/zip"
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"os"
	"path"
	"path/filepath"
	"sort"
	"strings"
	"syscall"
)

const game = "ReticulatingSplines.exe"
const updater = "RSUpdater.exe"
const sums = "SHA256SUMS.txt"
const maxUnpacked = 2 << 30

var errInvalid = errors.New("invalid package")
var errModified = errors.New("local file conflict")

type inventory map[string]string

func allowed(name string) bool {
	if !fs.ValidPath(name) || !filepath.IsLocal(name) || strings.ContainsAny(name, "\\:\r\n\x00") {
		return false
	}
	for _, part := range strings.Split(name, "/") {
		if strings.HasSuffix(part, ".") || strings.HasSuffix(part, " ") {
			return false
		}
	}
	switch name {
	case game, updater, sums, "ReticulatingSplines.pck", "VERSION.txt", "INSTALL.md", "LICENSE.txt", "THIRD_PARTY_NOTICES.md",
		"FluidSynth-corresponding-source.zip", "libfluidsynth-3.dll", "opensc2k_audio.dll", "opensc2k_formats.dll",
		"opensc2k_rendering.dll", "opensc2k_scripting.dll", "opensc2k_simulation.dll":
		return true
	}
	for _, prefix := range []string{"licenses/", "data/graphic/reticulating-splines/", "data/music/reticulating-splines/", "data/sounds/reticulating-splines/"} {
		if strings.HasPrefix(name, prefix) {
			return true
		}
	}
	return false
}

func parseInventory(data []byte) (inventory, error) {
	values := inventory{}
	seen := map[string]bool{}
	for _, line := range strings.Split(strings.TrimSuffix(string(data), "\n"), "\n") {
		digest, name, ok := strings.Cut(strings.TrimSuffix(line, "\r"), "  ")
		lower := strings.ToLower(name)
		if !ok || !allowed(name) || name == sums || seen[lower] || len(digest) != 64 {
			return nil, errInvalid
		}
		if _, err := hex.DecodeString(digest); err != nil {
			return nil, errInvalid
		}
		seen[lower] = true
		values[name] = strings.ToLower(digest)
	}
	for _, file := range []string{game, updater, "VERSION.txt", "ReticulatingSplines.pck"} {
		if values[file] == "" {
			return nil, errInvalid
		}
	}
	values[sums] = fmt.Sprintf("%x", sha256.Sum256(data))
	return values, nil
}

func fileDigest(root *os.Root, name string) (string, error) {
	file, err := root.Open(name)
	if err != nil {
		return "", err
	}
	defer file.Close()
	hash := sha256.New()
	if _, err = io.Copy(hash, file); err != nil {
		return "", err
	}
	return hex.EncodeToString(hash.Sum(nil)), nil
}

// Parse only the already authenticated archive. Never use a ZIP name as an absolute destination.
func extract(archive *zip.Reader, root *os.Root, stage, folder, version string) (inventory, error) {
	if len(archive.File) > 30000 {
		return nil, errInvalid
	}
	if err := root.Mkdir(stage, 0700); err != nil {
		return nil, err
	}
	var total uint64
	files := inventory{}
	seen := map[string]bool{}
	for _, entry := range archive.File {
		name, ok := strings.CutPrefix(entry.Name, folder+"/")
		if !ok {
			return nil, errInvalid
		}
		if entry.FileInfo().IsDir() {
			continue
		}
		lower := strings.ToLower(name)
		if !entry.Mode().IsRegular() || !allowed(name) || seen[lower] || entry.UncompressedSize64 > maxUnpacked-total {
			return nil, errInvalid
		}
		if (name == sums || name == "VERSION.txt") && entry.UncompressedSize64 > 8<<20 {
			return nil, errInvalid
		}
		total += entry.UncompressedSize64
		seen[lower] = true
		dst := stage + "/" + name
		if err := root.MkdirAll(path.Dir(dst), 0700); err != nil {
			return nil, err
		}
		hash, err := extractFile(entry, root, dst)
		if err != nil {
			return nil, err
		}
		files[name] = hash
	}
	data, err := root.ReadFile(stage + "/" + sums)
	if err != nil {
		return nil, err
	}
	expected, err := parseInventory(data)
	if err != nil || len(expected) != len(files) {
		return nil, errInvalid
	}
	for name, hash := range files {
		if expected[name] != hash {
			return nil, errInvalid
		}
	}
	label, err := root.ReadFile(stage + "/VERSION.txt")
	if err != nil || !bytes.HasPrefix(bytes.ReplaceAll(label, []byte("\r\n"), []byte("\n")), []byte("Reticulating Splines "+version+"\n")) {
		return nil, errInvalid
	}
	return files, nil
}

func extractFile(entry *zip.File, root *os.Root, dst string) (string, error) {
	in, err := entry.Open()
	if err != nil {
		return "", err
	}
	defer in.Close()
	out, err := root.OpenFile(dst, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600)
	if err != nil {
		return "", err
	}
	hash := sha256.New()
	n, copyErr := io.Copy(io.MultiWriter(out, hash), io.LimitReader(in, int64(entry.UncompressedSize64)+1))
	closeErr := out.Close()
	if copyErr != nil || uint64(n) != entry.UncompressedSize64 {
		return "", errInvalid
	}
	return hex.EncodeToString(hash.Sum(nil)), closeErr
}

func plain(root *os.Root, name string) (bool, error) {
	for current := name; current != "."; current = path.Dir(current) {
		info, err := root.Lstat(current)
		if errors.Is(err, fs.ErrNotExist) {
			continue
		}
		if err != nil {
			return false, err
		}
		if info.Sys().(*syscall.Win32FileAttributeData).FileAttributes&syscall.FILE_ATTRIBUTE_REPARSE_POINT != 0 {
			return false, errModified
		}
		if current == name && !info.Mode().IsRegular() {
			return false, errModified
		}
	}
	_, err := root.Lstat(name)
	if errors.Is(err, fs.ErrNotExist) {
		return false, nil
	}
	return err == nil, err
}

type plan struct {
	old, next inventory
	names     []string
}

func inspect(root *os.Root, stage string, next inventory) (plan, error) {
	if ok, err := plain(root, sums); err != nil || !ok {
		return plan{}, errModified
	}
	manifest, err := root.ReadFile(sums)
	if err != nil {
		return plan{}, err
	}
	old, err := parseInventory(manifest)
	if err != nil {
		return plan{}, err
	}
	p := plan{old: old, next: next}
	union := map[string]bool{}
	for name := range old {
		union[name] = true
	}
	for name := range next {
		union[name] = true
	}
	for name := range union {
		exists, err := plain(root, name)
		if err != nil {
			return plan{}, err
		}
		if exists {
			hash, err := fileDigest(root, name)
			if err != nil || hash != old[name] {
				return plan{}, errModified
			}
		} else if old[name] != "" {
			return plan{}, errModified
		}
		if next[name] != "" {
			source := stage + "/next/" + name
			if ok, err := plain(root, source); err != nil || !ok {
				return plan{}, errInvalid
			}
			hash, err := fileDigest(root, source)
			if err != nil || hash != next[name] {
				return plan{}, errInvalid
			}
		}
		if old[name] != next[name] {
			p.names = append(p.names, name)
		}
	}
	sort.Strings(p.names)
	return p, nil
}

// Preserve the previous files on the same volume. Restore in reverse order
// on any failed move, verification or process launch. Never delete user data.
func install(root *os.Root, stage string, p plan, start func() error) (err error) {
	backup := stage + "/previous/"
	if err = root.Mkdir(stage+"/previous", 0700); err != nil {
		return err
	}
	type move struct{ from, to string }
	var moves []move
	defer func() {
		if err == nil {
			return
		}
		for i := len(moves) - 1; i >= 0; i-- {
			m := moves[i]
			if undo := root.Rename(m.to, m.from); undo != nil {
				err = errors.Join(err, undo)
			}
		}
	}()
	shift := func(from, to string) error {
		if err := root.MkdirAll(path.Dir(to), 0700); err != nil {
			return err
		}
		if _, err := root.Lstat(to); !errors.Is(err, fs.ErrNotExist) {
			return errModified
		}
		if err := root.Rename(from, to); err != nil {
			return err
		}
		moves = append(moves, move{from, to})
		return nil
	}
	for _, name := range p.names {
		if p.old[name] != "" {
			if err = shift(name, backup+name); err != nil {
				return err
			}
		}
	}
	for _, name := range p.names {
		if p.next[name] != "" {
			if err = shift(stage+"/next/"+name, name); err != nil {
				return err
			}
		}
	}
	for name, expected := range p.next {
		hash, e := fileDigest(root, name)
		if e != nil || hash != expected {
			return errInvalid
		}
	}
	return start()
}
