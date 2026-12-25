package main

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"time"

	"go.mongodb.org/mongo-driver/bson"
	"go.mongodb.org/mongo-driver/bson/primitive"
	"go.mongodb.org/mongo-driver/mongo"
	"go.mongodb.org/mongo-driver/mongo/options"
	"go.mongodb.org/mongo-driver/x/mongo/driver/connstring"
)

type mongoStore struct {
	client *mongo.Client
	db     *mongo.Database
}

func openMongoStore(ctx context.Context, dsn string) (*mongoStore, error) {
	connectCtx, cancel := context.WithTimeout(ctx, 10*time.Second)
	defer cancel()
	client, err := mongo.Connect(connectCtx, options.Client().ApplyURI(dsn))
	if err != nil {
		return nil, fmt.Errorf("connect mongo: %w", err)
	}
	if err := client.Ping(connectCtx, nil); err != nil {
		return nil, fmt.Errorf("ping mongo: %w", err)
	}
	cs, err := connstring.ParseAndValidate(dsn)
	if err != nil {
		return nil, fmt.Errorf("parse mongo dsn: %w", err)
	}
	dbName := cs.Database
	if dbName == "" {
		dbName = "postbaby"
	}
	db := client.Database(dbName)
	s := &mongoStore{client: client, db: db}
	if err := s.ensureIndexes(ctx); err != nil {
		return nil, err
	}
	return s, nil
}

func (s *mongoStore) ensureIndexes(ctx context.Context) error {
	_, err := s.db.Collection("users").Indexes().CreateOne(ctx, mongo.IndexModel{
		Keys:    bson.D{{Key: "username", Value: 1}},
		Options: options.Index().SetUnique(true),
	})
	if err != nil {
		return err
	}
	_, err = s.db.Collection("sync_files").Indexes().CreateOne(ctx, mongo.IndexModel{
		Keys:    bson.D{{Key: "userId", Value: 1}, {Key: "path", Value: 1}},
		Options: options.Index().SetUnique(true),
	})
	return err
}

func (s *mongoStore) close() error {
	return s.client.Disconnect(context.Background())
}

func mongoNotFound(err error) bool { return errors.Is(err, mongo.ErrNoDocuments) }

func (s *mongoStore) ensureAdmin(ctx context.Context, username, passwordHash string) error {
	u, err := s.userByName(ctx, username)
	if err == nil && u != nil {
		if !u.IsAdmin {
			_, err = s.db.Collection("users").UpdateOne(ctx,
				bson.M{"id": u.ID}, bson.M{"$set": bson.M{"isAdmin": true}})
			return err
		}
		return nil
	}
	if !errors.Is(err, errNotFound) {
		return err
	}
	return s.createUser(ctx, user{
		ID: newID(), Username: username, PasswordHash: passwordHash,
		IsAdmin: true, CreateAt: nowMs(),
	})
}

func (s *mongoStore) createUser(ctx context.Context, u user) error {
	_, err := s.db.Collection("users").InsertOne(ctx, u)
	return err
}

func (s *mongoStore) userByName(ctx context.Context, username string) (*user, error) {
	var u user
	err := s.db.Collection("users").FindOne(ctx, bson.M{"username": username}).Decode(&u)
	if mongoNotFound(err) {
		return nil, errNotFound
	}
	if err != nil {
		return nil, err
	}
	return &u, nil
}

func (s *mongoStore) userByID(ctx context.Context, id string) (*user, error) {
	var u user
	err := s.db.Collection("users").FindOne(ctx, bson.M{"id": id}).Decode(&u)
	if mongoNotFound(err) {
		return nil, errNotFound
	}
	if err != nil {
		return nil, err
	}
	return &u, nil
}

func (s *mongoStore) listUsers(ctx context.Context, offset, limit int64) ([]user, error) {
	cursor, err := s.db.Collection("users").Find(ctx, bson.M{},
		options.Find().SetSort(bson.D{{Key: "createAt", Value: 1}}).SetSkip(offset).SetLimit(limit))
	if err != nil {
		return nil, err
	}
	var out []user
	if err := cursor.All(ctx, &out); err != nil {
		return nil, err
	}
	return out, nil
}

func (s *mongoStore) deleteUser(ctx context.Context, id string) error {
	for _, coll := range []string{"sessions", "sync_files", "docs"} {
		if _, err := s.db.Collection(coll).DeleteMany(ctx, bson.M{"userId": id}); err != nil {
			return err
		}
	}
	_, err := s.db.Collection("users").DeleteOne(ctx, bson.M{"id": id})
	return err
}

func (s *mongoStore) setPassword(ctx context.Context, id, passwordHash string) error {
	_, err := s.db.Collection("users").UpdateOne(ctx,
		bson.M{"id": id}, bson.M{"$set": bson.M{"passwordHash": passwordHash}})
	return err
}

func (s *mongoStore) createSession(ctx context.Context, sess session) error {
	_, err := s.db.Collection("sessions").InsertOne(ctx, sess)
	return err
}

func (s *mongoStore) sessionByToken(ctx context.Context, token string) (*session, error) {
	var sess session
	err := s.db.Collection("sessions").FindOne(ctx, bson.M{"token": token}).Decode(&sess)
	if mongoNotFound(err) {
		return nil, errNotFound
	}
	if err != nil {
		return nil, err
	}
	return &sess, nil
}

func (s *mongoStore) deleteSession(ctx context.Context, token string) error {
	_, err := s.db.Collection("sessions").DeleteOne(ctx, bson.M{"token": token})
	return err
}

func (s *mongoStore) purgeExpiredSessions(ctx context.Context) (int64, error) {
	res, err := s.db.Collection("sessions").DeleteMany(ctx, bson.M{"expireAt": bson.M{"$lt": nowMs()}})
	if err != nil {
		return 0, err
	}
	return res.DeletedCount, nil
}

func (s *mongoStore) getFile(ctx context.Context, userID, path string) (*syncFile, error) {
	var f syncFile
	err := s.db.Collection("sync_files").FindOne(ctx, bson.M{"userId": userID, "path": path}).Decode(&f)
	if mongoNotFound(err) {
		return nil, errNotFound
	}
	if err != nil {
		return nil, err
	}
	return &f, nil
}

func (s *mongoStore) putFile(ctx context.Context, f syncFile) error {
	f.Key = fileKey(f.UserID, f.Path)
	_, err := s.db.Collection("sync_files").ReplaceOne(ctx,
		bson.M{"userId": f.UserID, "path": f.Path}, f, options.Replace().SetUpsert(true))
	return err
}

func (s *mongoStore) deleteFile(ctx context.Context, userID, path string) error {
	_, err := s.db.Collection("sync_files").DeleteOne(ctx, bson.M{"userId": userID, "path": path})
	return err
}

func (s *mongoStore) listFiles(ctx context.Context, userID string) ([]syncFile, error) {
	cursor, err := s.db.Collection("sync_files").Find(ctx, bson.M{"userId": userID})
	if err != nil {
		return nil, err
	}
	var out []syncFile
	if err := cursor.All(ctx, &out); err != nil {
		return nil, err
	}
	return out, nil
}

func (s *mongoStore) listFilePaths(ctx context.Context, userID, prefix string) ([]string, error) {
	cursor, err := s.db.Collection("sync_files").Find(ctx,
		bson.M{"userId": userID},
		options.Find().SetProjection(bson.M{"path": 1}).SetSort(bson.M{"path": 1}))
	if err != nil {
		return nil, err
	}
	var rows []struct {
		Path string `bson:"path"`
	}
	if err := cursor.All(ctx, &rows); err != nil {
		return nil, err
	}
	out := []string{}
	for _, row := range rows {
		if strings.HasPrefix(row.Path, prefix) {
			out = append(out, row.Path)
		}
	}
	return out, nil
}

func (s *mongoStore) upsertDoc(ctx context.Context, d publishDoc) error {
	_, err := s.db.Collection("docs").ReplaceOne(ctx,
		bson.M{"id": d.ID, "userId": d.UserID}, d, options.Replace().SetUpsert(true))
	return err
}

func (s *mongoStore) getDoc(ctx context.Context, id string) (*publishDoc, error) {
	var d publishDoc
	err := s.db.Collection("docs").FindOne(ctx, bson.M{"id": id}).Decode(&d)
	if mongoNotFound(err) {
		return nil, errNotFound
	}
	if err != nil {
		return nil, err
	}
	d.RefreshHours = storedRefreshHours(d.RefreshHours)
	return &d, nil
}

func (s *mongoStore) deleteDoc(ctx context.Context, userID, id string) error {
	_, err := s.db.Collection("docs").DeleteOne(ctx, bson.M{"id": id, "userId": userID})
	return err
}

func (s *mongoStore) listDocs(ctx context.Context, userID string) ([]publishDoc, error) {
	cursor, err := s.db.Collection("docs").Find(ctx, bson.M{"userId": userID},
		options.Find().SetSort(bson.D{{Key: "updateAt", Value: -1}}))
	if err != nil {
		return nil, err
	}
	var out []publishDoc
	if err := cursor.All(ctx, &out); err != nil {
		return nil, err
	}
	for i := range out {
		out[i].RefreshHours = storedRefreshHours(out[i].RefreshHours)
	}
	return out, nil
}

func (s *mongoStore) exportAll(ctx context.Context) (map[string][]json.RawMessage, error) {
	out := map[string][]json.RawMessage{}
	tables := map[string]any{
		"users":      user{},
		"sessions":   session{},
		"sync_files": syncFile{},
		"docs":       publishDoc{},
	}
	for name := range tables {
		cursor, err := s.db.Collection(name).Find(ctx, bson.M{})
		if err != nil {
			return nil, err
		}
		var docs []bson.M
		if err := cursor.All(ctx, &docs); err != nil {
			return nil, err
		}
		var rows []json.RawMessage
		for _, doc := range docs {
			delete(doc, "_id")
			for k, v := range doc {
				if bin, ok := v.(primitive.Binary); ok {
					doc[k] = base64.StdEncoding.EncodeToString(bin.Data)
				}
			}
			raw, err := json.Marshal(doc)
			if err != nil {
				return nil, err
			}
			rows = append(rows, raw)
		}
		out[name] = rows
	}
	return out, nil
}

func (s *mongoStore) importAll(ctx context.Context, data map[string][]json.RawMessage) error {
	for _, raw := range data["users"] {
		var u user
		if err := json.Unmarshal(raw, &u); err != nil {
			return err
		}
		if _, err := s.userByID(ctx, u.ID); errors.Is(err, errNotFound) {
			if err := s.createUser(ctx, u); err != nil {
				return err
			}
		}
	}
	for _, raw := range data["sessions"] {
		var sess session
		if err := json.Unmarshal(raw, &sess); err != nil {
			return err
		}
		if _, err := s.sessionByToken(ctx, sess.Token); errors.Is(err, errNotFound) {
			if err := s.createSession(ctx, sess); err != nil {
				return err
			}
		}
	}
	for _, raw := range data["sync_files"] {
		var f syncFile
		if err := json.Unmarshal(raw, &f); err != nil {
			return err
		}
		if err := s.putFile(ctx, f); err != nil {
			return err
		}
	}
	for _, raw := range data["docs"] {
		var d publishDoc
		if err := json.Unmarshal(raw, &d); err != nil {
			return err
		}
		d.RefreshHours = normalizeRefreshHours(d.RefreshHours)
		if err := s.upsertDoc(ctx, d); err != nil {
			return err
		}
	}
	return nil
}
