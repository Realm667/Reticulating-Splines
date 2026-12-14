// Standalone Windows helper, built once per architecture. No shell, elevation,
// user-supplied URLs, alternate install roots or forced process termination.
package main

import (
	"archive/zip"
	"context"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"runtime"
	"strconv"
	"strings"
	"syscall"
	"time"
)

const downloads = "https://github.com/Realm667/Reticulating-Splines/releases/download/v"
const domain = "ReticulatingSplines/windows/v1\n"

var publicKey string // set by the build from the pinned release public key
var validStage = regexp.MustCompile("^\\.rs-update-[a-f0-9]{32}$")
var versionPattern = regexp.MustCompile("^(0|[1-9][0-9]{0,4})\\.(0|[1-9][0-9]{0,4})\\.(0|[1-9][0-9]{0,4})(?:-(beta|rc)\\.([1-9][0-9]{0,4}))?$")

func arch() string {
	if runtime.GOARCH == "amd64" {
		return "x64"
	}
	return runtime.GOARCH
}

func newer(target, current string) bool {
	a, b := versionPattern.FindStringSubmatch(target), versionPattern.FindStringSubmatch(current)
	if a == nil || b == nil {
		return false
	}
	for i := 1; i <= 5; i++ {
		if i == 4 {
			rank := map[string]int{"beta": 1, "rc": 2, "": 3}
			if a[i] != b[i] {
				return rank[a[i]] > rank[b[i]]
			}
		} else if a[i] != b[i] {
			x, _ := strconv.Atoi(a[i])
			y, _ := strconv.Atoi(b[i])
			return x > y
		}
	}
	return false
}

type manifest struct {
	Version, Arch, SHA256, Notes string
	Size                         int64
}

func authenticate(raw []byte, version, platform string, key ed25519.PublicKey) (manifest, error) {
	var signed struct{ Payload, Signature []byte }
	var m manifest
	if len(key) != ed25519.PublicKeySize || json.Unmarshal(raw, &signed) != nil ||
		!ed25519.Verify(key, append([]byte(domain), signed.Payload...), signed.Signature) ||
		json.Unmarshal(signed.Payload, &m) != nil || m.Version != version || m.Arch != platform ||
		m.Size <= 0 || m.Size > 1<<30 || len(m.SHA256) != 64 || len(m.Notes) > 65536 || m.Notes == "" {
		return m, errInvalid
	}
	return m, nil
}

func fetch(ctx context.Context, url string, limit int64, out io.Writer) error {
	req, err := http.NewRequestWithContext(ctx, "GET", url, nil)
	if err != nil {
		return err
	}
	req.Header.Set("User-Agent", "ReticulatingSplines")
	client := http.Client{Timeout: 15 * time.Minute, CheckRedirect: func(next *http.Request, via []*http.Request) error {
		host := next.URL.Hostname()
		if len(via) > 4 || next.URL.Scheme != "https" || (host != "github.com" && host != "release-assets.githubusercontent.com" && host != "objects.githubusercontent.com") {
			return errInvalid
		}
		return nil
	}}
	response, err := client.Do(req)
	if err != nil {
		return err
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK || response.ContentLength > limit {
		return errInvalid
	}
	n, err := io.Copy(out, io.LimitReader(response.Body, limit+1))
	if err != nil {
		return err
	}
	if n > limit {
		return errInvalid
	}
	return nil
}

type session struct {
	root   *os.Root
	stage  string
	parent syscall.Handle
}

func (s session) exists(file string) bool {
	_, err := s.root.Lstat(s.stage + "/" + file)
	return err == nil
}
func (s session) notify(file string, data []byte) error {
	tmp := s.stage + "/tmp-" + file
	if err := s.root.WriteFile(tmp, data, 0600); err != nil {
		return err
	}
	return s.root.Rename(tmp, s.stage+"/"+file)
}
func (s session) wait(ctx context.Context, file string) error {
	for !s.exists(file) {
		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-time.After(150 * time.Millisecond):
		}
	}
	return ctx.Err()
}

type progress struct {
	s             session
	size, n, last int64
}

func (p *progress) Write(data []byte) (int, error) {
	p.n += int64(len(data))
	percent := p.n * 100 / p.size
	if percent != p.last {
		p.last = percent
		_ = p.s.notify("progress", []byte(strconv.FormatInt(percent, 10)))
	}
	return len(data), nil
}

func (s session) prepare(ctx context.Context, target string, key ed25519.PublicKey) (inventory, error) {
	label, err := s.root.ReadFile("VERSION.txt")
	if err != nil {
		return nil, err
	}
	line, _, _ := strings.Cut(string(label), "\n")
	current, ok := strings.CutPrefix(strings.TrimSpace(line), "Reticulating Splines ")
	if !ok || !newer(target, current) {
		return nil, errInvalid
	}
	base := downloads + target + "/"
	var raw strings.Builder
	if err := fetch(ctx, base+"ReticulatingSplines-windows-"+arch()+".json", 128<<10, &raw); err != nil {
		return nil, err
	}
	m, err := authenticate([]byte(raw.String()), target, arch(), key)
	if err != nil {
		return nil, err
	}
	if err = s.notify("notes", []byte(m.Notes)); err != nil {
		return nil, err
	}
	if err = s.wait(ctx, "download"); err != nil {
		return nil, err
	}
	archive := s.stage + "/package.zip"
	out, err := s.root.OpenFile(archive, os.O_CREATE|os.O_EXCL|os.O_RDWR, 0600)
	if err != nil {
		return nil, err
	}
	defer out.Close()
	folder := "ReticulatingSplines-" + target + "-windows-" + arch()
	hash := sha256.New()
	meter := &progress{s: s, size: m.Size}
	if err = fetch(ctx, base+folder+".zip", m.Size, io.MultiWriter(out, hash, meter)); err != nil {
		return nil, err
	}
	if meter.n != m.Size || fmt.Sprintf("%x", hash.Sum(nil)) != m.SHA256 {
		return nil, errInvalid
	}
	z, err := zip.NewReader(out, m.Size)
	if err != nil {
		return nil, err
	}
	return extract(z, s.root, s.stage+"/next", folder, target)
}

func (s session) run(target string, key ed25519.PublicKey) error {
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Minute)
	defer cancel()
	done := make(chan struct{})
	go func() {
		defer close(done)
		for ctx.Err() == nil {
			result, err := syscall.WaitForSingleObject(s.parent, 200)
			if err != nil || result == syscall.WAIT_OBJECT_0 || s.exists("cancel") {
				cancel()
				return
			}
		}
	}()
	defer func() { cancel(); <-done }()
	defer s.root.Remove(s.stage + "/package.zip")
	next, err := s.prepare(ctx, target, key)
	if err != nil {
		return err
	}
	checked, err := inspect(s.root, s.stage, next)
	if err != nil {
		return err
	}
	if ctx.Err() != nil {
		return ctx.Err()
	}
	if err = s.notify("ready", nil); err != nil {
		return err
	}
	// A close without the explicit install marker must never install.
	<-ctx.Done()
	if !s.exists("install") || s.exists("cancel") {
		return context.Canceled
	}
	if result, err := syscall.WaitForSingleObject(s.parent, 0); err != nil || result != syscall.WAIT_OBJECT_0 {
		return context.Canceled
	}
	var code uint32
	if syscall.GetExitCodeProcess(s.parent, &code) != nil || code != 0 {
		return context.Canceled
	}
	start := func(args ...string) error {
		cmd := exec.Command(filepath.Join(s.root.Name(), game), args...)
		cmd.Dir = s.root.Name()
		return cmd.Start()
	}
	p, err := inspect(s.root, s.stage, next)
	if err == nil {
		err = install(s.root, s.stage, p, func() error { return start() })
	}
	if err != nil {
		if hash, e := fileDigest(s.root, game); e == nil && hash == checked.old[game] {
			_ = start("--", "--rs-update-failed")
		}
	}
	return err
}

func main() {
	key, err := base64.StdEncoding.DecodeString(publicKey)
	if err != nil || len(key) != ed25519.PublicKeySize {
		os.Exit(1)
	}
	if len(os.Args) == 2 && os.Args[1] == "--self-test" {
		root, e := os.OpenRoot(".")
		if e != nil {
			os.Exit(1)
		}
		defer root.Close()
		if _, e = inspect(root, "", nil); e != nil {
			os.Exit(1)
		}
		return
	}
	if len(os.Args) != 3 {
		os.Exit(2)
	}
	binary, err := os.Executable()
	if err != nil {
		os.Exit(2)
	}
	dir := filepath.Dir(binary)
	stage := filepath.Base(dir)
	if !validStage.MatchString(stage) || !versionPattern.MatchString(os.Args[1]) {
		os.Exit(2)
	}
	pid, err := strconv.ParseUint(os.Args[2], 10, 32)
	if err != nil || int(pid) != os.Getppid() {
		os.Exit(2)
	}
	parent, err := syscall.OpenProcess(syscall.SYNCHRONIZE|0x1000, false, uint32(pid))
	if err != nil {
		os.Exit(2)
	}
	defer syscall.CloseHandle(parent)
	root, err := os.OpenRoot(filepath.Dir(dir))
	if err != nil {
		os.Exit(2)
	}
	defer root.Close()
	s := session{root, stage, parent}
	if err = s.run(os.Args[1], key); err != nil {
		if errors.Is(err, errModified) {
			_ = s.notify("conflict", nil)
		}
		if !s.exists("previous") {
			_ = root.RemoveAll(stage + "/next")
		}
		os.Exit(1)
	}
	_ = root.RemoveAll(stage + "/next")
}
