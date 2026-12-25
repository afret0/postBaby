package main

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"log/slog"
	"net/http"
	"os"
	"strings"
	"time"

	_ "github.com/go-sql-driver/mysql"
	"golang.org/x/crypto/bcrypt"
	_ "modernc.org/sqlite"
)

type config struct {
	Addr         string `json:"addr"`
	Backend      string `json:"backend"`
	DSN          string `json:"dsn"`
	AdminUser    string `json:"adminUser"`
	AdminPass    string `json:"adminPass"`
	MaxBodyMB    int    `json:"maxBodyMB"`
	TokenTTLDays int    `json:"tokenTTLDays"`
}

func loadConfig(path string, flagCfg config) (config, error) {
	cfg := config{
		Addr:         ":8090",
		Backend:      "sqlite",
		DSN:          "postbaby.db",
		AdminUser:    "admin",
		MaxBodyMB:    10,
		TokenTTLDays: 30,
	}
	if path != "" {
		raw, err := os.ReadFile(path)
		if err != nil {
			return cfg, fmt.Errorf("read config: %w", err)
		}
		if err := json.Unmarshal(raw, &cfg); err != nil {
			return cfg, fmt.Errorf("parse config: %w", err)
		}
	}
	if flagCfg.Addr != "" {
		cfg.Addr = flagCfg.Addr
	}
	if flagCfg.Backend != "" {
		cfg.Backend = flagCfg.Backend
	}
	if flagCfg.DSN != "" {
		cfg.DSN = flagCfg.DSN
	}
	if flagCfg.AdminUser != "" {
		cfg.AdminUser = flagCfg.AdminUser
	}
	if flagCfg.AdminPass != "" {
		cfg.AdminPass = flagCfg.AdminPass
	}
	switch cfg.Backend {
	case "sqlite", "mongodb", "mysql":
	default:
		return cfg, fmt.Errorf("unsupported backend %q, want sqlite|mongodb|mysql", cfg.Backend)
	}
	if cfg.TokenTTLDays <= 0 {
		cfg.TokenTTLDays = 30
	}
	if cfg.MaxBodyMB <= 0 {
		cfg.MaxBodyMB = 10
	}
	return cfg, nil
}

type user struct {
	ID           string `json:"id" bson:"id"`
	Username     string `json:"username" bson:"username"`
	PasswordHash string `json:"passwordHash" bson:"passwordHash"`
	IsAdmin      bool   `json:"isAdmin" bson:"isAdmin"`
	CreateAt     int64  `json:"createAt" bson:"createAt"`
}

type syncFile struct {
	Key      string `json:"key" bson:"key"`
	UserID   string `json:"userId" bson:"userId"`
	Path     string `json:"path" bson:"path"`
	Content  []byte `json:"content" bson:"content"`
	Etag     string `json:"etag" bson:"etag"`
	UpdateAt int64  `json:"updateAt" bson:"updateAt"`
}

type publishDoc struct {
	ID           string `json:"id" bson:"id"`
	UserID       string `json:"userId" bson:"userId"`
	Name         string `json:"name" bson:"name"`
	Password     string `json:"password" bson:"password"`
	Collection   []byte `json:"collection" bson:"collection"`
	UpdateAt     int64  `json:"updateAt" bson:"updateAt"`
	RefreshHours int    `json:"refreshHours" bson:"refreshHours"`
}

type session struct {
	Token    string `json:"token" bson:"token"`
	UserID   string `json:"userId" bson:"userId"`
	ExpireAt int64  `json:"expireAt" bson:"expireAt"`
}

type store interface {
	ensureAdmin(ctx context.Context, username, passwordHash string) error
	userByName(ctx context.Context, username string) (*user, error)
	userByID(ctx context.Context, id string) (*user, error)
	createUser(ctx context.Context, u user) error
	listUsers(ctx context.Context, offset int64, limit int64) ([]user, error)
	deleteUser(ctx context.Context, id string) error
	setPassword(ctx context.Context, id, passwordHash string) error
	createSession(ctx context.Context, s session) error
	sessionByToken(ctx context.Context, token string) (*session, error)
	deleteSession(ctx context.Context, token string) error
	purgeExpiredSessions(ctx context.Context) (int64, error)
	getFile(ctx context.Context, userID, path string) (*syncFile, error)
	putFile(ctx context.Context, f syncFile) error
	deleteFile(ctx context.Context, userID, path string) error
	listFiles(ctx context.Context, userID string) ([]syncFile, error)
	listFilePaths(ctx context.Context, userID, prefix string) ([]string, error)
	upsertDoc(ctx context.Context, d publishDoc) error
	getDoc(ctx context.Context, id string) (*publishDoc, error)
	deleteDoc(ctx context.Context, userID, id string) error
	listDocs(ctx context.Context, userID string) ([]publishDoc, error)
	exportAll(ctx context.Context) (map[string][]json.RawMessage, error)
	importAll(ctx context.Context, data map[string][]json.RawMessage) error
	close() error
}

var errNotFound = errors.New("not found")

func nowMs() int64 { return time.Now().UnixMilli() }

func newID() string {
	b := make([]byte, 16)
	_, _ = rand.Read(b)
	return hex.EncodeToString(b)
}

func hashPassword(password string) string {
	pre := sha256.Sum256([]byte(password))
	sum, err := bcrypt.GenerateFromPassword([]byte(hex.EncodeToString(pre[:])), bcrypt.DefaultCost)
	if err != nil {
		slog.Error("fail, bcrypt 生成失败回退旧格式", "err", err)
		return legacyHashPassword(password)
	}
	return "bcrypt$" + string(sum)
}

func checkPassword(password, stored string) bool {
	if encoded, ok := strings.CutPrefix(stored, "bcrypt$"); ok {
		pre := sha256.Sum256([]byte(password))
		return bcrypt.CompareHashAndPassword([]byte(encoded), []byte(hex.EncodeToString(pre[:]))) == nil
	}
	return checkLegacyPassword(password, stored)
}

func passwordNeedsUpgrade(stored string) bool {
	return !strings.HasPrefix(stored, "bcrypt$")
}

func legacyHashPassword(password string) string {
	salt := make([]byte, 8)
	_, _ = rand.Read(salt)
	sum := sha256.Sum256(append(salt, []byte(password)...))
	return hex.EncodeToString(salt) + "$" + hex.EncodeToString(sum[:])
}

func checkLegacyPassword(password, stored string) bool {
	parts := strings.SplitN(stored, "$", 2)
	if len(parts) != 2 {
		return false
	}
	salt, err := hex.DecodeString(parts[0])
	if err != nil {
		return false
	}
	sum := sha256.Sum256(append(salt, []byte(password)...))
	return hex.EncodeToString(sum[:]) == parts[1]
}

func etagOf(content []byte) string {
	sum := sha256.Sum256(content)
	return `"` + hex.EncodeToString(sum[:]) + `"`
}

func main() {
	var flagCfg config
	var configPath, migrateFrom, migrateFromDSN, migrateTo, migrateToDSN string
	flag.StringVar(&configPath, "config", "", "config json path")
	flag.StringVar(&flagCfg.Addr, "addr", "", "listen addr, default :8090")
	flag.StringVar(&flagCfg.Backend, "backend", "", "sqlite|mongodb|mysql")
	flag.StringVar(&flagCfg.DSN, "dsn", "", "backend dsn")
	flag.StringVar(&flagCfg.AdminUser, "admin-user", "", "bootstrap admin username")
	flag.StringVar(&flagCfg.AdminPass, "admin-pass", "", "bootstrap admin password")
	flag.StringVar(&migrateFrom, "migrate-from", "", "migrate source backend")
	flag.StringVar(&migrateFromDSN, "migrate-from-dsn", "", "migrate source dsn")
	flag.StringVar(&migrateTo, "migrate-to", "", "migrate target backend")
	flag.StringVar(&migrateToDSN, "migrate-to-dsn", "", "migrate target dsn")
	flag.Parse()

	if migrateFrom != "" || migrateTo != "" {
		if err := runMigrate(migrateFrom, migrateFromDSN, migrateTo, migrateToDSN); err != nil {
			slog.Error("fail, 迁移失败", "err", err)
			os.Exit(1)
		}
		return
	}

	cfg, err := loadConfig(configPath, flagCfg)
	if err != nil {
		slog.Error("fail, 配置加载失败", "err", err)
		os.Exit(1)
	}
	ctx := context.Background()
	st, err := openStore(ctx, cfg.Backend, cfg.DSN)
	if err != nil {
		slog.Error("fail, 存储打开失败", "backend", cfg.Backend, "err", err)
		os.Exit(1)
	}
	defer st.close()
	if cfg.AdminPass != "" {
		if err := st.ensureAdmin(ctx, cfg.AdminUser, hashPassword(cfg.AdminPass)); err != nil {
			slog.Error("fail, 初始管理员创建失败", "err", err)
			os.Exit(1)
		}
		slog.Info("done, 初始管理员就绪", "username", cfg.AdminUser)
	}
	srv := &apiServer{cfg: cfg, st: st}
	mux := http.NewServeMux()
	srv.routes(mux)
	httpSrv := &http.Server{
		Addr:              cfg.Addr,
		Handler:           mux,
		ReadHeaderTimeout: 10 * time.Second,
	}
	slog.Info("recv, 服务启动", "addr", cfg.Addr, "backend", cfg.Backend)
	if err := httpSrv.ListenAndServe(); err != nil {
		slog.Error("fail, HTTP 服务退出", "err", err)
		os.Exit(1)
	}
}

func openStore(ctx context.Context, backend, dsn string) (store, error) {
	switch backend {
	case "sqlite":
		return openSQLStore(ctx, "sqlite", dsn)
	case "mysql":
		return openSQLStore(ctx, "mysql", dsn)
	case "mongodb":
		return openMongoStore(ctx, dsn)
	default:
		return nil, fmt.Errorf("unsupported backend %q", backend)
	}
}

func runMigrate(fromBackend, fromDSN, toBackend, toDSN string) error {
	if fromBackend == "" || fromDSN == "" || toBackend == "" || toDSN == "" {
		return errors.New("migrate requires -migrate-from/-migrate-from-dsn/-migrate-to/-migrate-to-dsn")
	}
	if fromBackend == toBackend && fromDSN == toDSN {
		return errors.New("migrate source and target are identical")
	}
	ctx := context.Background()
	src, err := openStore(ctx, fromBackend, fromDSN)
	if err != nil {
		return fmt.Errorf("open source: %w", err)
	}
	defer src.close()
	dst, err := openStore(ctx, toBackend, toDSN)
	if err != nil {
		return fmt.Errorf("open target: %w", err)
	}
	defer dst.close()
	data, err := src.exportAll(ctx)
	if err != nil {
		return fmt.Errorf("export: %w", err)
	}
	if err := dst.importAll(ctx, data); err != nil {
		return fmt.Errorf("import: %w", err)
	}
	for table, rows := range data {
		slog.Info("done, 表迁移完成", "table", table, "rows", len(rows))
	}
	return nil
}
