package main

import (
	"strings"
	"testing"
)

func TestBcryptHashRoundtrip(t *testing.T) {
	stored := hashPassword("secret-pass")
	if !strings.HasPrefix(stored, "bcrypt$") {
		t.Fatalf("stored = %.20s, want bcrypt$ prefix", stored)
	}
	if !checkPassword("secret-pass", stored) {
		t.Fatal("correct password rejected")
	}
	if checkPassword("wrong", stored) {
		t.Fatal("wrong password accepted")
	}
	if passwordNeedsUpgrade(stored) {
		t.Fatal("fresh bcrypt hash marked for upgrade")
	}
}

func TestLegacyHashStillVerifiesAndNeedsUpgrade(t *testing.T) {
	stored := legacyHashPassword("old-pass")
	if !checkPassword("old-pass", stored) {
		t.Fatal("legacy password rejected")
	}
	if checkPassword("nope", stored) {
		t.Fatal("legacy wrong password accepted")
	}
	if !passwordNeedsUpgrade(stored) {
		t.Fatal("legacy hash not marked for upgrade")
	}
}

func TestLongPasswordStillBcrypt(t *testing.T) {
	long := strings.Repeat("x", 200)
	stored := hashPassword(long)
	if !strings.HasPrefix(stored, "bcrypt$") {
		t.Fatalf("long password fell back: %.20s", stored)
	}
	if !checkPassword(long, stored) {
		t.Fatal("long password rejected")
	}
}
