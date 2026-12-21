package main

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"strings"

	"github.com/volcengine/ve-tos-golang-sdk/v2/tos"
	"github.com/volcengine/ve-tos-golang-sdk/v2/tos/enum"
)

const (
	maxAssetBytes    = 25 * 1024 * 1024 // 25 MiB
	presignTTLSecond = 900              // 15 minutes
)

var (
	ErrInvalidAsset = errors.New("invalid asset request")
	sha256HexRegex  = regexp.MustCompile(`^[0-9a-f]{64}$`)
	allowedAssetExt = map[string]string{
		"png":  "image/png",
		"jpg":  "image/jpeg",
		"jpeg": "image/jpeg",
		"webp": "image/webp",
	}
)

type TOSConfig struct {
	AccessKey string
	SecretKey string
	Endpoint  string
	Region    string
	Bucket    string
	Prefix    string
}

func tosConfigFromEnv() TOSConfig {
	prefix := strings.Trim(strings.TrimSpace(os.Getenv("TOS_ASSET_PREFIX")), "/")
	if prefix == "" {
		prefix = "17board-assets"
	}
	return TOSConfig{
		AccessKey: strings.TrimSpace(os.Getenv("TOS_ACCESS_KEY")),
		SecretKey: strings.TrimSpace(os.Getenv("TOS_SECRET_KEY")),
		Endpoint:  strings.TrimSpace(os.Getenv("TOS_ENDPOINT")),
		Region:    strings.TrimSpace(os.Getenv("TOS_REGION")),
		Bucket:    strings.TrimSpace(os.Getenv("TOS_BUCKET")),
		Prefix:    prefix,
	}
}

func (c TOSConfig) isConfigured() bool {
	return c.AccessKey != "" && c.SecretKey != "" && c.Endpoint != "" && c.Region != "" && c.Bucket != ""
}

type PresignUploadResponse struct {
	Exists    bool   `json:"exists"`
	UploadURL string `json:"uploadUrl,omitempty"`
	Method    string `json:"method,omitempty"`
}

type AssetStore struct {
	dataDir string
	tosCfg  TOSConfig
	tosCli  *tos.ClientV2
}

func NewAssetStore(dataDir string, cfg TOSConfig) (*AssetStore, error) {
	store := &AssetStore{
		dataDir: dataDir,
		tosCfg:  cfg,
	}
	if cfg.isConfigured() {
		cli, err := tos.NewClientV2(
			cfg.Endpoint,
			tos.WithRegion(cfg.Region),
			tos.WithCredentials(tos.NewStaticCredentials(cfg.AccessKey, cfg.SecretKey)),
		)
		if err != nil {
			return nil, fmt.Errorf("init tos client: %w", err)
		}
		store.tosCli = cli
	}
	return store, nil
}

func (a *AssetStore) TOSEnabled() bool {
	return a.tosCli != nil
}

func validateAssetMeta(hash, ext string) (string, string, string, error) {
	h := strings.ToLower(strings.TrimSpace(hash))
	if !sha256HexRegex.MatchString(h) {
		return "", "", "", fmt.Errorf("%w: assetHash must be 64 lowercase hex chars", ErrInvalidAsset)
	}
	e := strings.ToLower(strings.TrimSpace(ext))
	ct, ok := allowedAssetExt[e]
	if !ok {
		return "", "", "", fmt.Errorf("%w: unsupported ext %q", ErrInvalidAsset, ext)
	}
	return h, e, ct, nil
}

func (a *AssetStore) objectKey(spaceID, hash, ext string) string {
	return fmt.Sprintf("%s/%s/%s.%s", a.tosCfg.Prefix, spaceID, hash, ext)
}

func (a *AssetStore) localPath(spaceID, hash, ext string) string {
	return filepath.Join(a.dataDir, "assets", spaceID, fmt.Sprintf("%s.%s", hash, ext))
}

func (a *AssetStore) PresignUpload(ctx context.Context, spaceID, hash, ext string, size int64, _ *http.Request) (*PresignUploadResponse, error) {
	h, e, _, err := validateAssetMeta(hash, ext)
	if err != nil {
		return nil, err
	}
	if size < 0 || size > maxAssetBytes {
		return nil, fmt.Errorf("%w: size exceeds limit", ErrInvalidAsset)
	}

	if a.tosCli != nil {
		key := a.objectKey(spaceID, h, e)
		_, headErr := a.tosCli.HeadObjectV2(ctx, &tos.HeadObjectV2Input{
			Bucket: a.tosCfg.Bucket,
			Key:    key,
		})
		if headErr == nil {
			return &PresignUploadResponse{Exists: true}, nil
		}
		if code := tos.StatusCode(headErr); code != http.StatusNotFound {
			return nil, fmt.Errorf("tos head object (status=%d): %w", code, headErr)
		}
		signed, err := a.tosCli.PreSignedURL(&tos.PreSignedURLInput{
			HTTPMethod: enum.HttpMethodPut,
			Bucket:     a.tosCfg.Bucket,
			Key:        key,
			Expires:    presignTTLSecond,
		})
		if err != nil {
			return nil, fmt.Errorf("tos presign put: %w", err)
		}
		return &PresignUploadResponse{
			Exists:    false,
			UploadURL: signed.SignedUrl,
			Method:    "PUT",
		}, nil
	}

	// Local filesystem CAS fallback (for tests / self-hosted without TOS).
	p := a.localPath(spaceID, h, e)
	if _, statErr := os.Stat(p); statErr == nil {
		return &PresignUploadResponse{Exists: true}, nil
	}
	return &PresignUploadResponse{
		Exists:    false,
		UploadURL: fmt.Sprintf("v1/assets/blob/%s?ext=%s", h, e),
		Method:    "PUT",
	}, nil
}

func (a *AssetStore) PresignDownload(ctx context.Context, spaceID, hash, ext string, _ *http.Request) (string, error) {
	h, e, _, err := validateAssetMeta(hash, ext)
	if err != nil {
		return "", err
	}
	if a.tosCli != nil {
		key := a.objectKey(spaceID, h, e)
		_, headErr := a.tosCli.HeadObjectV2(ctx, &tos.HeadObjectV2Input{
			Bucket: a.tosCfg.Bucket,
			Key:    key,
		})
		if headErr != nil {
			if tos.StatusCode(headErr) == http.StatusNotFound {
				return "", ErrNotFound
			}
			return "", fmt.Errorf("tos head object: %w", headErr)
		}
		signed, err := a.tosCli.PreSignedURL(&tos.PreSignedURLInput{
			HTTPMethod: enum.HttpMethodGet,
			Bucket:     a.tosCfg.Bucket,
			Key:        key,
			Expires:    presignTTLSecond,
		})
		if err != nil {
			return "", fmt.Errorf("tos presign get: %w", err)
		}
		return signed.SignedUrl, nil
	}

	p := a.localPath(spaceID, h, e)
	if _, err := os.Stat(p); err != nil {
		if os.IsNotExist(err) {
			return "", ErrNotFound
		}
		return "", err
	}
	return fmt.Sprintf("v1/assets/blob/%s?ext=%s", h, e), nil
}

func (a *AssetStore) PutLocalBlob(spaceID, hash, ext string, data []byte) error {
	h, e, _, err := validateAssetMeta(hash, ext)
	if err != nil {
		return err
	}
	sum := sha256.Sum256(data)
	actual := hex.EncodeToString(sum[:])
	if actual != h {
		return fmt.Errorf("%w: sha256 mismatch (got %s)", ErrInvalidAsset, actual)
	}
	p := a.localPath(spaceID, h, e)
	if err := os.MkdirAll(filepath.Dir(p), 0o755); err != nil {
		return err
	}
	tmp := p + ".tmp"
	if err := os.WriteFile(tmp, data, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, p)
}

func (a *AssetStore) GetLocalBlob(spaceID, hash, ext string) ([]byte, string, error) {
	h, e, ct, err := validateAssetMeta(hash, ext)
	if err != nil {
		return nil, "", err
	}
	p := a.localPath(spaceID, h, e)
	data, err := os.ReadFile(p)
	if err != nil {
		if os.IsNotExist(err) {
			return nil, "", ErrNotFound
		}
		return nil, "", err
	}
	return data, ct, nil
}
