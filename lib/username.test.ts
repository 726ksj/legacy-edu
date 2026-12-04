import { describe, expect, it } from "vitest";
import { isValidUsername, normalizeUsername } from "./username";

describe("isValidUsername", () => {
  it("accepts 6+ chars mixing lowercase letters and digits", () => {
    expect(isValidUsername("teacher01")).toBe(true);
    expect(isValidUsername("abc123")).toBe(true);
  });

  it("rejects letters-only or digits-only", () => {
    expect(isValidUsername("abcdefgh")).toBe(false);
    expect(isValidUsername("12345678")).toBe(false);
  });

  it("rejects too short and too long", () => {
    expect(isValidUsername("ab12")).toBe(false);
    expect(isValidUsername("abcde")).toBe(false);
    expect(isValidUsername("a1".repeat(16))).toBe(false);
  });

  it("rejects symbols, spaces, Korean and uppercase", () => {
    expect(isValidUsername("hello 123")).toBe(false);
    expect(isValidUsername("a1b2c3.d")).toBe(false);
    expect(isValidUsername("a@b123.com")).toBe(false);
    expect(isValidUsername("한글아이디12")).toBe(false);
    expect(isValidUsername("Abcd1234")).toBe(false);
  });
});

describe("normalizeUsername", () => {
  it("trims and lowercases", () => {
    expect(normalizeUsername("  AbCd1 ")).toBe("abcd1");
  });
});
