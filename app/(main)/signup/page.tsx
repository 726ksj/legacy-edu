"use client";

import Link from "next/link";
import Script from "next/script";
import { useActionState, useRef, useState } from "react";
import {
  signup,
  signupStaffMember,
  checkUsernameAvailable,
  checkMemberCode,
  type SignupState,
} from "./actions";
import { PASSWORD_REQUIREMENT_TEXT } from "@/lib/password";
import { formatPhoneInput } from "@/lib/phone";
import {
  isValidUsername,
  normalizeUsername,
  USERNAME_REQUIREMENT_TEXT,
} from "@/lib/username";

const initialState: SignupState = {};

type Role = "student" | "teacher" | "assistant";

type CodeStatus =
  | { kind: "idle" }
  | { kind: "checking" }
  | { kind: "valid" }
  | { kind: "message"; text: string };

type UsernameStatus =
  | { kind: "idle" }
  | { kind: "checking" }
  | { kind: "available" }
  | { kind: "taken" }
  | { kind: "message"; text: string };

declare global {
  interface Window {
    daum: {
      Postcode: new (options: {
        oncomplete: (data: { zonecode: string; roadAddress: string }) => void;
      }) => { embed: (container: HTMLElement) => void };
    };
  }
}

export default function SignupPage() {
  const [role, setRole] = useState<Role>("student");
  const isStaff = role !== "student";
  const [studentState, studentFormAction, studentPending] = useActionState(
    signup,
    initialState,
  );
  const [staffState, staffFormAction, staffPending] = useActionState(
    signupStaffMember,
    initialState,
  );

  const { state, formAction, isPending } = isStaff
    ? { state: staffState, formAction: staffFormAction, isPending: staffPending }
    : {
        state: studentState,
        formAction: studentFormAction,
        isPending: studentPending,
      };

  const [zonecode, setZonecode] = useState("");
  const [roadAddress, setRoadAddress] = useState("");
  const [detailAddress, setDetailAddress] = useState("");
  const [searchOpen, setSearchOpen] = useState(false);
  const postcodeContainerRef = useRef<HTMLDivElement>(null);
  const [password, setPassword] = useState("");
  const [confirmPassword, setConfirmPassword] = useState("");
  const [phone, setPhone] = useState("");
  const [guardianPhone, setGuardianPhone] = useState("");
  const [usernameStatus, setUsernameStatus] = useState<UsernameStatus>({
    kind: "idle",
  });
  const [name, setName] = useState("");
  const [codeStatus, setCodeStatus] = useState<CodeStatus>({ kind: "idle" });
  const passwordMismatch =
    confirmPassword.length > 0 && password !== confirmPassword;

  const fullAddress =
    [roadAddress, detailAddress].filter(Boolean).join(" ") +
    (zonecode ? ` (${zonecode})` : "");

  function openAddressSearch() {
    setSearchOpen(true);
  }

  // 팝업 창 대신 모달 안에 검색창을 직접 그려서, 팝업 차단의 영향을 받지 않게 함
  function mountPostcode(container: HTMLDivElement | null) {
    postcodeContainerRef.current = container;
    if (!container || !window.daum) return;
    container.innerHTML = "";
    new window.daum.Postcode({
      oncomplete: (data) => {
        setZonecode(data.zonecode);
        setRoadAddress(data.roadAddress);
        setSearchOpen(false);
      },
    }).embed(container);
  }

  if (state.success) {
    return (
      <section className="mx-auto flex w-full max-w-md flex-1 flex-col items-center justify-center gap-4 px-4 py-6 text-center sm:px-6 sm:py-16">
        <h1 className="text-2xl font-bold text-zinc-900">회원가입 완료</h1>
        <p className="text-zinc-500">가입이 완료되었습니다. 로그인해주세요.</p>
        <Link
          href="/login"
          className="rounded-md bg-brand px-5 py-2.5 text-sm font-semibold text-white hover:bg-brand-dark"
        >
          로그인하러 가기
        </Link>
      </section>
    );
  }

  return (
    <section className="mx-auto flex w-full max-w-md flex-1 flex-col justify-center gap-6 px-4 py-6 sm:px-6 sm:py-16">
      <h1 className="text-3xl font-bold text-zinc-900">회원가입</h1>

      <Script
        src="https://t1.kakaocdn.net/mapjsapi/bundle/postcode/prod/postcode.v2.js"
        strategy="afterInteractive"
      />

      <form action={formAction} className="flex flex-col gap-4">
        {isStaff && <input type="hidden" name="role" value={role} />}

        <div className="flex gap-3">
          <div className="flex-1">
            <Field
              label="이름"
              name="name"
              value={name}
              onChange={(e) => {
                setName(e.target.value);
                setCodeStatus({ kind: "idle" });
              }}
            />
          </div>
          <div className="w-24">
            <label className="flex flex-col gap-1.5 text-sm font-medium text-zinc-700">
              구분
              <select
                value={role}
                onChange={(e) => {
                  setRole(e.target.value as Role);
                  setCodeStatus({ kind: "idle" });
                }}
                className="rounded-md border border-zinc-300 px-3 py-2 text-sm text-zinc-900 outline-none focus:border-brand"
              >
                <option value="student">학생</option>
                <option value="teacher">강사</option>
                <option value="assistant">조교</option>
              </select>
            </label>
          </div>
        </div>

        <CodeField
          role={role}
          name={name}
          status={codeStatus}
          onStatusChange={setCodeStatus}
        />

        <>
            <div className="flex flex-col gap-1.5 text-sm font-medium text-zinc-700">
              주소
              <div className="flex gap-2">
                <input
                  value={zonecode}
                  readOnly
                  placeholder="우편번호"
                  className="w-24 rounded-md border border-zinc-300 bg-zinc-50 px-3 py-2 text-sm text-zinc-900 outline-none"
                />
                <button
                  type="button"
                  onClick={openAddressSearch}
                  className="shrink-0 rounded-md border border-zinc-300 px-3 py-2 text-sm font-semibold text-zinc-700 hover:border-brand hover:text-brand-dark"
                >
                  주소 검색
                </button>
              </div>
              <input
                value={roadAddress}
                readOnly
                placeholder="주소 검색을 눌러주세요"
                className="rounded-md border border-zinc-300 bg-zinc-50 px-3 py-2 text-sm text-zinc-900 outline-none"
              />
              <input
                value={detailAddress}
                onChange={(e) => setDetailAddress(e.target.value)}
                placeholder="상세주소 (동/호수 등)"
                className="rounded-md border border-zinc-300 px-3 py-2 text-sm text-zinc-900 outline-none focus:border-brand"
              />
              <input type="hidden" name="address" value={fullAddress} />
            </div>

            {searchOpen && (
              <div
                className="fixed inset-0 z-50 flex items-center justify-center bg-black/40 px-4"
                onClick={() => setSearchOpen(false)}
              >
                <div
                  className="w-full max-w-sm rounded-lg bg-white p-4 text-left shadow-lg"
                  onClick={(e) => e.stopPropagation()}
                >
                  <div className="mb-2 flex items-center justify-between">
                    <p className="text-sm font-bold text-zinc-900">
                      주소 검색
                    </p>
                    <button
                      type="button"
                      onClick={() => setSearchOpen(false)}
                      className="text-xs text-zinc-400 hover:text-zinc-600"
                    >
                      닫기
                    </button>
                  </div>
                  <div ref={mountPostcode} className="h-96 w-full" />
                </div>
              </div>
            )}
        </>

        <Field
          label="전화번호"
          name="phone"
          type="tel"
          placeholder="010-0000-0000"
          value={phone}
          onChange={(e) => setPhone(formatPhoneInput(e.target.value))}
        />

        {!isStaff && (
          <>
            <Field
              label="보호자 전화번호"
              name="guardianPhone"
              type="tel"
              placeholder="010-0000-0000"
              value={guardianPhone}
              onChange={(e) => setGuardianPhone(formatPhoneInput(e.target.value))}
            />
            <div className="flex gap-3">
              <div className="flex-1">
                <Field label="학교" name="school" placeholder="예: 분당고등학교" />
              </div>
              <div className="w-24">
                <label className="flex flex-col gap-1.5 text-sm font-medium text-zinc-700">
                  학년
                  <select
                    name="grade"
                    required
                    defaultValue=""
                    className="rounded-md border border-zinc-300 px-3 py-2 text-sm text-zinc-900 outline-none focus:border-brand"
                  >
                    <option value="" disabled>
                      선택
                    </option>
                    <option value="고1">고1</option>
                    <option value="고2">고2</option>
                    <option value="고3">고3</option>
                  </select>
                </label>
              </div>
            </div>
          </>
        )}

        <Field
          label="이메일"
          name="email"
          type="email"
          placeholder="example@naver.com"
        />

        <UsernameField status={usernameStatus} onStatusChange={setUsernameStatus} />

        <Field
          label="비밀번호"
          name="password"
          type="password"
          value={password}
          onChange={(e) => setPassword(e.target.value)}
          hint={PASSWORD_REQUIREMENT_TEXT}
        />
        <div className="flex flex-col gap-1.5">
          <Field
            label="비밀번호 확인"
            name="confirmPassword"
            type="password"
            value={confirmPassword}
            onChange={(e) => setConfirmPassword(e.target.value)}
          />
          {passwordMismatch && (
            <p className="text-xs font-medium text-red-500">
              비밀번호가 일치하지 않습니다.
            </p>
          )}
        </div>

        {state.error && (
          <p className="text-sm font-medium text-red-500">{state.error}</p>
        )}

        <button
          type="submit"
          disabled={
            isPending ||
            passwordMismatch ||
            usernameStatus.kind === "taken" ||
            usernameStatus.kind === "checking" ||
            codeStatus.kind === "message" ||
            codeStatus.kind === "checking"
          }
          className="rounded-md bg-brand px-5 py-2.5 text-sm font-semibold text-white hover:bg-brand-dark disabled:opacity-60"
        >
          {isPending ? "가입 처리 중..." : "회원가입"}
        </button>
      </form>
    </section>
  );
}

// 회원코드 입력칸. 이름/구분과 코드가 서로 맞는지 "코드확인" 버튼(또는 칸을
// 벗어날 때)으로 미리 알려준다. 이름이나 구분이 바뀌면 이전 결과는 지운다.
// 서버는 가입할 때 같은 기준으로 한 번 더 확인한다.
function CodeField({
  role,
  name,
  status,
  onStatusChange,
}: {
  role: Role;
  name: string;
  status: CodeStatus;
  onStatusChange: (status: CodeStatus) => void;
}) {
  const [value, setValue] = useState("");
  const requestIdRef = useRef(0);

  async function check(raw: string) {
    const code = raw.trim();
    if (!code) {
      onStatusChange({ kind: "idle" });
      return;
    }
    if (!name.trim()) {
      onStatusChange({ kind: "message", text: "이름을 먼저 입력해주세요." });
      return;
    }

    const requestId = ++requestIdRef.current;
    onStatusChange({ kind: "checking" });
    try {
      const result = await checkMemberCode(role, name, code);
      if (requestId !== requestIdRef.current) return;
      if (result.status === "valid") onStatusChange({ kind: "valid" });
      else onStatusChange({ kind: "message", text: result.message });
    } catch {
      if (requestId !== requestIdRef.current) return;
      onStatusChange({
        kind: "message",
        text: "확인 중 오류가 발생했습니다. 잠시 후 다시 시도해주세요.",
      });
    }
  }

  const borderClass =
    status.kind === "valid"
      ? "border-emerald-500 focus:border-emerald-500"
      : status.kind === "message"
        ? "border-red-400 focus:border-red-400"
        : "border-zinc-300 focus:border-brand";

  return (
    <div className="flex flex-col gap-1.5 text-sm font-medium text-zinc-700">
      <label htmlFor="signup-member-code">회원코드</label>
      <div className="flex gap-2">
        <input
          id="signup-member-code"
          name="memberCode"
          value={value}
          onChange={(e) => {
            requestIdRef.current++;
            setValue(e.target.value);
            onStatusChange({ kind: "idle" });
          }}
          onBlur={() => {
            if (status.kind === "idle" && value.trim() && name.trim()) {
              void check(value);
            }
          }}
          placeholder="회원코드를 입력하세요"
          autoComplete="off"
          required
          className={`min-w-0 flex-1 rounded-md border px-3 py-2 text-sm text-zinc-900 outline-none ${borderClass}`}
        />
        <button
          type="button"
          onClick={() => void check(value)}
          disabled={status.kind === "checking"}
          className="shrink-0 rounded-md border border-zinc-300 px-3 py-2 text-sm font-semibold text-zinc-700 hover:border-brand hover:text-brand-dark disabled:opacity-60"
        >
          코드확인
        </button>
      </div>
      {status.kind === "checking" && (
        <span className="text-xs font-semibold text-zinc-500">확인 중...</span>
      )}
      {status.kind === "valid" && (
        <span className="text-xs font-semibold text-emerald-600">
          ✓ 이름과 회원코드가 확인되었습니다.
        </span>
      )}
      {status.kind === "message" && (
        <span className="text-xs font-semibold text-red-500">{status.text}</span>
      )}
    </div>
  );
}

// 아이디 입력칸. "중복확인" 버튼을 누르거나 칸을 벗어나면(blur) 사용 가능한지
// 확인해서 결과를 입력칸 바로 아래에 색으로 눈에 띄게 보여준다. 값이
// 바뀌면 이전 결과는 지운다. 서버는 가입할 때 한 번 더 확인한다.
function UsernameField({
  status,
  onStatusChange,
}: {
  status: UsernameStatus;
  onStatusChange: (status: UsernameStatus) => void;
}) {
  const [value, setValue] = useState("");
  // 확인 요청이 겹칠 때 늦게 도착한 이전 응답이 최신 결과를 덮어쓰지 않게
  // 마지막으로 보낸 요청 번호만 반영한다.
  const requestIdRef = useRef(0);

  async function check(raw: string) {
    const username = normalizeUsername(raw);
    if (!username) {
      onStatusChange({ kind: "idle" });
      return;
    }
    if (!isValidUsername(username)) {
      onStatusChange({
        kind: "message",
        text: `아이디는 ${USERNAME_REQUIREMENT_TEXT}로 입력해주세요.`,
      });
      return;
    }

    const requestId = ++requestIdRef.current;
    onStatusChange({ kind: "checking" });
    try {
      const result = await checkUsernameAvailable(username);
      if (requestId !== requestIdRef.current) return;
      if (result.status === "available") onStatusChange({ kind: "available" });
      else if (result.status === "taken") onStatusChange({ kind: "taken" });
      else onStatusChange({ kind: "message", text: result.message });
    } catch {
      if (requestId !== requestIdRef.current) return;
      onStatusChange({
        kind: "message",
        text: "확인 중 오류가 발생했습니다. 잠시 후 다시 시도해주세요.",
      });
    }
  }

  const borderClass =
    status.kind === "available"
      ? "border-emerald-500 focus:border-emerald-500"
      : status.kind === "taken" || status.kind === "message"
        ? "border-red-400 focus:border-red-400"
        : "border-zinc-300 focus:border-brand";

  return (
    <div className="flex flex-col gap-1.5 text-sm font-medium text-zinc-700">
      <label htmlFor="signup-username">
        아이디
        <span className="ml-2 text-xs font-normal text-zinc-400">
          {USERNAME_REQUIREMENT_TEXT}
        </span>
      </label>
      <div className="flex gap-2">
        <input
          id="signup-username"
          name="username"
          value={value}
          onChange={(e) => {
            requestIdRef.current++;
            setValue(e.target.value.toLowerCase());
            onStatusChange({ kind: "idle" });
          }}
          onBlur={() => {
            if (status.kind === "idle") void check(value);
          }}
          autoComplete="username"
          autoCapitalize="none"
          spellCheck={false}
          required
          className={`min-w-0 flex-1 rounded-md border px-3 py-2 text-sm text-zinc-900 outline-none ${borderClass}`}
        />
        <button
          type="button"
          onClick={() => void check(value)}
          disabled={status.kind === "checking"}
          className="shrink-0 rounded-md border border-zinc-300 px-3 py-2 text-sm font-semibold text-zinc-700 hover:border-brand hover:text-brand-dark disabled:opacity-60"
        >
          중복확인
        </button>
      </div>
      {status.kind === "checking" && (
        <span className="text-xs font-semibold text-zinc-500">확인 중...</span>
      )}
      {status.kind === "available" && (
        <span className="text-xs font-semibold text-emerald-600">
          ✓ 사용할 수 있는 아이디입니다.
        </span>
      )}
      {status.kind === "taken" && (
        <span className="text-xs font-semibold text-red-500">
          ✕ 이미 사용 중인 아이디입니다. 다른 아이디를 입력해주세요.
        </span>
      )}
      {status.kind === "message" && (
        <span className="text-xs font-semibold text-red-500">{status.text}</span>
      )}
    </div>
  );
}

function Field({
  label,
  name,
  type = "text",
  placeholder,
  value,
  onChange,
  hint,
}: {
  label: string;
  name: string;
  type?: string;
  placeholder?: string;
  value?: string;
  onChange?: (e: React.ChangeEvent<HTMLInputElement>) => void;
  hint?: string;
}) {
  return (
    <label className="flex flex-col gap-1.5 text-sm font-medium text-zinc-700">
      <span>
        {label}
        {hint && (
          <span className="ml-2 text-xs font-normal text-zinc-400">{hint}</span>
        )}
      </span>
      <input
        name={name}
        type={type}
        placeholder={placeholder}
        value={value}
        onChange={onChange}
        required
        className="rounded-md border border-zinc-300 px-3 py-2 text-sm text-zinc-900 outline-none focus:border-brand"
      />
    </label>
  );
}
