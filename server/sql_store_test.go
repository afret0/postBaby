package main

import (
	"context"
	"fmt"
	"path/filepath"
	"sync"
	"testing"
)

func openTestSQLStore(t *testing.T) *sqlStore {
	t.Helper()
	st, err := openSQLStore(context.Background(), "sqlite", filepath.Join(t.TempDir(), "test.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { st.close() })
	return st
}

func TestPutFileUpsertOverwrites(t *testing.T) {
	st := openTestSQLStore(t)
	ctx := context.Background()
	for i := 1; i <= 2; i++ {
		content := []byte(fmt.Sprintf(`{"v":%d}`, i))
		if err := st.putFile(ctx, syncFile{UserID: "u1", Path: "requests/r1.json", Content: content, Etag: etagOf(content), UpdateAt: int64(i)}); err != nil {
			t.Fatal(err)
		}
	}
	f, err := st.getFile(ctx, "u1", "requests/r1.json")
	if err != nil {
		t.Fatal(err)
	}
	if string(f.Content) != `{"v":2}` {
		t.Fatalf("content = %s, want latest write", f.Content)
	}
	files, err := st.listFiles(ctx, "u1")
	if err != nil {
		t.Fatal(err)
	}
	if len(files) != 1 {
		t.Fatalf("files = %d, want 1 (upsert duplicated row)", len(files))
	}
}

func TestPutFileConcurrentSamePath(t *testing.T) {
	st := openTestSQLStore(t)
	ctx := context.Background()
	var wg sync.WaitGroup
	errs := make(chan error, 16)
	for i := 0; i < 16; i++ {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			content := []byte(fmt.Sprintf(`{"v":%d}`, i))
			if err := st.putFile(ctx, syncFile{UserID: "u1", Path: "manifest.json", Content: content, Etag: etagOf(content), UpdateAt: int64(i)}); err != nil {
				errs <- err
			}
		}(i)
	}
	wg.Wait()
	close(errs)
	for err := range errs {
		t.Fatalf("concurrent put failed: %v", err)
	}
	if _, err := st.getFile(ctx, "u1", "manifest.json"); err != nil {
		t.Fatal(err)
	}
}

func TestUpsertDocForeignOwnerIgnored(t *testing.T) {
	st := openTestSQLStore(t)
	ctx := context.Background()
	if err := st.upsertDoc(ctx, publishDoc{ID: "d1", UserID: "owner", Name: "first", Collection: []byte(`{}`), UpdateAt: 1}); err != nil {
		t.Fatal(err)
	}
	if err := st.upsertDoc(ctx, publishDoc{ID: "d1", UserID: "intruder", Name: "hacked", Collection: []byte(`{"x":1}`), UpdateAt: 2}); err != nil {
		t.Fatal(err)
	}
	d, err := st.getDoc(ctx, "d1")
	if err != nil {
		t.Fatal(err)
	}
	if d.UserID != "owner" || d.Name != "first" {
		t.Fatalf("foreign upsert changed doc: %+v", d)
	}
	if err := st.upsertDoc(ctx, publishDoc{ID: "d1", UserID: "owner", Name: "second", Collection: []byte(`{}`), UpdateAt: 3}); err != nil {
		t.Fatal(err)
	}
	d, err = st.getDoc(ctx, "d1")
	if err != nil {
		t.Fatal(err)
	}
	if d.Name != "second" {
		t.Fatalf("owner upsert did not update: %+v", d)
	}
}

func TestPurgeExpiredSessions(t *testing.T) {
	st := openTestSQLStore(t)
	ctx := context.Background()
	if err := st.createSession(ctx, session{Token: "expired", UserID: "u1", ExpireAt: nowMs() - 1000}); err != nil {
		t.Fatal(err)
	}
	if err := st.createSession(ctx, session{Token: "live", UserID: "u1", ExpireAt: nowMs() + 86400000}); err != nil {
		t.Fatal(err)
	}
	removed, err := st.purgeExpiredSessions(ctx)
	if err != nil {
		t.Fatal(err)
	}
	if removed != 1 {
		t.Fatalf("removed = %d, want 1", removed)
	}
	if _, err := st.sessionByToken(ctx, "live"); err != nil {
		t.Fatal(err)
	}
	if _, err := st.sessionByToken(ctx, "expired"); err == nil {
		t.Fatal("expired session survived purge")
	}
}

func TestDeleteUserCascades(t *testing.T) {
	st := openTestSQLStore(t)
	ctx := context.Background()
	if err := st.createUser(ctx, user{ID: "u1", Username: "alice", PasswordHash: "x", CreateAt: 1}); err != nil {
		t.Fatal(err)
	}
	if err := st.createSession(ctx, session{Token: "t1", UserID: "u1", ExpireAt: nowMs() + 1000}); err != nil {
		t.Fatal(err)
	}
	if err := st.putFile(ctx, syncFile{UserID: "u1", Path: "manifest.json", Content: []byte(`{}`), Etag: "e", UpdateAt: 1}); err != nil {
		t.Fatal(err)
	}
	if err := st.upsertDoc(ctx, publishDoc{ID: "d1", UserID: "u1", Collection: []byte(`{}`), UpdateAt: 1}); err != nil {
		t.Fatal(err)
	}
	if err := st.deleteUser(ctx, "u1"); err != nil {
		t.Fatal(err)
	}
	if _, err := st.userByID(ctx, "u1"); err == nil {
		t.Fatal("user survived delete")
	}
	if _, err := st.sessionByToken(ctx, "t1"); err == nil {
		t.Fatal("session survived delete")
	}
	if _, err := st.getFile(ctx, "u1", "manifest.json"); err == nil {
		t.Fatal("file survived delete")
	}
	if _, err := st.getDoc(ctx, "d1"); err == nil {
		t.Fatal("doc survived delete")
	}
}
