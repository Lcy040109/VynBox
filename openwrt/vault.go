package main

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
)

const maxLibrary = 512 * 1024

type librarySnapshot struct {
	Sources  []sourceLabel `json:"sources,omitempty"`
	Apply    bool          `json:"apply,omitempty"`
	Library  proxyLibrary  `json:"library"`
	Revision string        `json:"revision"`
	Groups   []string      `json:"groups,omitempty"`
}

func (l proxyLibrary) active() bool {
	for _, chain := range l.Chains {
		if chain.Enabled {
			return true
		}
	}
	return false
}

// Persist a per-installation key separately from the ciphertext. Changing the API token
// does not lose saved resources. Root access can still read both files.
func (s CoreSpec) vaultCipher(create bool) (cipher.AEAD, error) {
	file := filepath.Join(s.WorkDir, ".isp.key")
	key, err := os.ReadFile(file)
	if create && errors.Is(err, os.ErrNotExist) {
		key = make([]byte, 32)
		if _, err = rand.Read(key); err != nil {
			return nil, err
		}
		f, err := os.OpenFile(file, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600)
		if err != nil {
			return nil, err
		}
		_, err = f.Write(key)
		closeErr := f.Close()
		if err != nil || closeErr != nil {
			return nil, errors.New("密钥保存失败")
		}
	} else if err != nil {
		return nil, err
	}
	block, err := aes.NewCipher(key)
	if err != nil {
		return nil, err
	}
	return cipher.NewGCMWithRandomNonce(block)
}

func (s CoreSpec) loadLibrary() (librarySnapshot, error) {
	snap := librarySnapshot{Revision: "empty", Library: proxyLibrary{Resources: []proxyResource{}, Chains: []proxyChain{}}}
	raw, err := os.ReadFile(filepath.Join(s.WorkDir, ".isp.bin"))
	if errors.Is(err, os.ErrNotExist) {
		if _, statErr := os.Stat(filepath.Join(s.WorkDir, ".isp.key")); !errors.Is(statErr, os.ErrNotExist) {
			return snap, errors.New("代理库丢失，已阻止启动")
		}
		return snap, nil
	}
	if err != nil {
		return snap, err
	}
	c, err := s.vaultCipher(false)
	if err != nil {
		return snap, err
	}
	body, err := c.Open(nil, nil, raw, nil)
	if err != nil {
		return snap, errors.New("代理库认证失败，已阻止启动")
	}
	digest := sha256.Sum256(raw)
	snap.Revision = hex.EncodeToString(digest[:])
	err = json.Unmarshal(body, &snap.Library)
	return snap, err
}

func (s CoreSpec) storeLibrary(lib proxyLibrary) error {
	body, err := json.Marshal(lib)
	if err != nil || len(body) > maxLibrary {
		return errors.New("代理库超出 512 KiB 上限")
	}
	if err := os.MkdirAll(s.WorkDir, 0700); err != nil {
		return err
	}
	c, err := s.vaultCipher(true)
	if err != nil {
		return err
	}
	tmp, err := os.CreateTemp(s.WorkDir, ".isp-*.tmp")
	if err != nil {
		return err
	}
	defer os.Remove(tmp.Name())
	_, err = tmp.Write(c.Seal(nil, nil, body, nil))
	closeErr := tmp.Close()
	if err != nil || closeErr != nil {
		return errors.New("代理库写入失败")
	}
	return os.Rename(tmp.Name(), filepath.Join(s.WorkDir, ".isp.bin"))
}

func (s CoreSpec) runtimeConfig() (*runtimeSnapshot, error) {
	snap, err := s.loadLibrary()
	if err != nil {
		return nil, err
	}
	source, err := os.ReadFile(s.ConfigPath)
	if err != nil {
		return nil, err
	}
	live := &runtimeSnapshot{path: s.ConfigPath, base: sha256.Sum256(source), private: snap.Library.active()}
	if live.private {
		live.library = snap.Library
		live.path, err = s.prepare(string(source), snap.Library)
	}
	return live, err
}
