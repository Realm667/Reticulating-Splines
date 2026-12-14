package main

import (
	"archive/zip"
	"bytes"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"syscall"
	"testing"
	"time"
)

const target = "1.0.0-beta.5"
const stage = ".rs-update-00000000000000000000000000000000"
const pack = "data/graphic/reticulating-splines/pack.json"
const city = "data/cities/My City.sc2x"

func must(t *testing.T, e error) {
	t.Helper()
	if e != nil {
		t.Fatal(e)
	}
}
func dir(t *testing.T) *os.Root {
	r, e := os.OpenRoot(t.TempDir())
	must(t, e)
	t.Cleanup(func() { r.Close() })
	must(t, r.Mkdir(stage, 0700))
	return r
}
func files(version string, exe []byte) map[string][]byte {
	f := map[string][]byte{game: exe, updater: []byte(version), "VERSION.txt": []byte("Reticulating Splines " + version + "\n"), "ReticulatingSplines.pck": []byte(version), pack: []byte("bundled")}
	var b strings.Builder
	for k, v := range f {
		fmt.Fprintf(&b, "%x  %s\n", sha256.Sum256(v), k)
	}
	f[sums] = []byte(b.String())
	return f
}
func previous(t *testing.T, r *os.Root, exe []byte) {
	f := files("1.0.0-beta.4", exe)
	f[city] = []byte("my city")
	for k, v := range f {
		must(t, r.MkdirAll(filepath.Dir(k), 0700))
		must(t, r.WriteFile(k, v, 0600))
	}
}
func archive(t *testing.T, f map[string][]byte) []byte {
	var b bytes.Buffer
	w := zip.NewWriter(&b)
	for k, v := range f {
		out, e := w.Create("ReticulatingSplines-" + target + "-windows-" + arch() + "/" + k)
		must(t, e)
		_, e = out.Write(v)
		must(t, e)
	}
	must(t, w.Close())
	return b.Bytes()
}
func unpack(t *testing.T, r *os.Root, f map[string][]byte) (inventory, error) {
	data := archive(t, f)
	z, e := zip.NewReader(bytes.NewReader(data), int64(len(data)))
	must(t, e)
	return extract(z, r, stage+"/next", "ReticulatingSplines-"+target+"-windows-"+arch(), target)
}
func expect(t *testing.T, r *os.Root, name, value string) {
	t.Helper()
	b, e := r.ReadFile(name)
	must(t, e)
	if string(b) != value {
		t.Fatal(name)
	}
}
func TestRollbackAndConflicts(t *testing.T) {
	for _, mode := range []string{"launch", "move", "local", "staging", "success"} {
		t.Run(mode, func(t *testing.T) {
			r := dir(t)
			previous(t, r, []byte("old"))
			next, e := unpack(t, r, files(target, []byte("new")))
			must(t, e)
			if mode == "local" {
				must(t, r.WriteFile(pack, []byte("custom"), 0600))
			}
			if mode == "staging" {
				must(t, r.WriteFile(stage+"/next/"+game, []byte("tampered"), 0600))
			}
			p, e := inspect(r, stage, next)
			if mode == "local" || mode == "staging" {
				if e == nil {
					t.Fatal("accepted changed files")
				}
				expect(t, r, game, "old")
				return
			}
			must(t, e)
			if mode == "move" {
				must(t, r.Remove(stage+"/next/VERSION.txt"))
			}
			e = install(r, stage, p, func() error {
				if mode == "launch" {
					return errors.New("launch failed")
				}
				return nil
			})
			if mode == "success" {
				must(t, e)
				expect(t, r, game, "new")
				expect(t, r, stage+"/previous/"+game, "old")
			} else {
				if e == nil {
					t.Fatal("did not roll back")
				}
				expect(t, r, game, "old")
				expect(t, r, updater, "1.0.0-beta.4")
			}
			expect(t, r, city, "my city")
		})
	}
}
func TestArchiveBoundaries(t *testing.T) {
	for _, bad := range []string{city, "data/settings.cfg", "../escape", "licenses/../escape", "licenses/CON", "licenses/file:stream", "licenses/unsafe.", "licenses/evil\\escape", "LOCAL-BUILD.json", "licenses/link "} {
		if allowed(bad) {
			t.Fatal(bad)
		}
	}
	f := files(target, nil)
	f[city] = nil
	if _, e := unpack(t, dir(t), f); e == nil {
		t.Fatal("accepted personal files")
	}
	f = files(target, nil)
	f[game] = []byte("changed")
	if _, e := unpack(t, dir(t), f); e == nil {
		t.Fatal("accepted inventory mismatch")
	}
	if newer(target, target) || newer(target, "1.0.0") || newer("1.0.0-beta.2", "1.0.0-beta.10") || !newer("1.0.0", target) || newer("../bad", target) {
		t.Fatal("version order")
	}
}
func signed(t *testing.T, b []byte) ([]byte, ed25519.PublicKey) {
	pub, priv, e := ed25519.GenerateKey(rand.Reader)
	must(t, e)
	raw, e := json.Marshal(manifest{target, arch(), fmt.Sprintf("%x", sha256.Sum256(b)), "signed notes", int64(len(b))})
	must(t, e)
	msg, e := json.Marshal(map[string][]byte{"payload": raw, "signature": ed25519.Sign(priv, append([]byte(domain), raw...))})
	must(t, e)
	return msg, pub
}
func TestSignature(t *testing.T) {
	msg, k := signed(t, []byte("fixture"))
	_, e := authenticate(msg, target, arch(), k)
	must(t, e)
	for _, p := range [][2]string{{target, "other"}, {"1.0.0", arch()}} {
		if _, e := authenticate(msg, p[0], p[1], k); e == nil {
			t.Fatal(p)
		}
	}
	k[0] ^= 1
	if _, e := authenticate(msg, target, arch(), k); e == nil {
		t.Fatal("accepted wrong key")
	}
}

type fixtures map[string][]byte

func (f fixtures) RoundTrip(req *http.Request) (*http.Response, error) {
	data, ok := f[req.URL.String()]
	if !ok {
		return nil, errors.New("unexpected URL")
	}
	return &http.Response{StatusCode: 200, Body: io.NopCloser(bytes.NewReader(data)), ContentLength: int64(len(data))}, nil
}

// A real Windows process holds the old EXE open. Only HTTP is substituted.
func TestMain(m *testing.M) {
	if os.Getenv("RS_TEST_GAME") != "yes" {
		os.Exit(m.Run())
	}
	if b, _ := os.ReadFile("VERSION.txt"); strings.Contains(string(b), target) {
		if os.WriteFile("restarted", []byte("yes"), 0600) != nil {
			os.Exit(8)
		}
		os.Exit(0)
	}
	for _, pair := range [][2]string{{"notes", "download"}, {"ready", "install"}} {
		deadline := time.Now().Add(20 * time.Second)
		for {
			if _, e := os.Stat(stage + "/" + pair[0]); e == nil {
				break
			}
			if time.Now().After(deadline) {
				os.Exit(7)
			}
			time.Sleep(30 * time.Millisecond)
		}
		if pair[1] == "install" && os.Getenv("RS_TEST_MODE") == "close" {
			os.Exit(0)
		}
		if os.WriteFile(stage+"/"+pair[1], nil, 0600) != nil {
			os.Exit(9)
		}
	}
	if os.Getenv("RS_TEST_MODE") == "crash" {
		os.Exit(4)
	}
	os.Exit(0)
}
func TestWindowsProcess(t *testing.T) {
	for _, mode := range []string{"close", "crash", "install"} {
		t.Run(mode, func(t *testing.T) {
			r := dir(t)
			self, e := os.Executable()
			must(t, e)
			exe, e := os.ReadFile(self)
			must(t, e)
			previous(t, r, append(bytes.Clone(exe), []byte("old")...))
			data := archive(t, files(target, exe))
			msg, k := signed(t, data)
			base := downloads + target + "/ReticulatingSplines-"
			orig := http.DefaultTransport
			defer func() { http.DefaultTransport = orig }()
			http.DefaultTransport = fixtures{base + "windows-" + arch() + ".json": msg, base + target + "-windows-" + arch() + ".zip": data}
			t.Setenv("RS_TEST_GAME", "yes")
			t.Setenv("RS_TEST_MODE", mode)
			cmd := exec.Command(filepath.Join(r.Name(), game))
			cmd.Dir = r.Name()
			must(t, cmd.Start())
			h, e := syscall.OpenProcess(syscall.SYNCHRONIZE|0x1000, false, uint32(cmd.Process.Pid))
			must(t, e)
			defer syscall.CloseHandle(h)
			s := session{r, stage, h}
			e = s.run(target, k)
			if e != nil {
				t.Log(e)
			}
			exit := cmd.Wait()
			if mode == "crash" {
				if cmd.ProcessState.ExitCode() != 4 {
					t.Fatal("expected abnormal game exit")
				}
			} else {
				must(t, exit)
			}
			expect(t, r, city, "my city")
			if mode != "install" {
				if e == nil {
					t.Fatal("installed without consent")
				}
				expect(t, r, updater, "1.0.0-beta.4")
				return
			}
			must(t, e)
			expect(t, r, updater, target)
			for i := 0; i < 200; i++ {
				if _, e := r.Stat("restarted"); e == nil {
					break
				}
				time.Sleep(50 * time.Millisecond)
			}
			expect(t, r, "restarted", "yes")
			time.Sleep(150 * time.Millisecond)
		})
	}
}
