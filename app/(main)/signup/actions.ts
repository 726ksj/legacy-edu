"use server";

import { createAdminClient } from "@/lib/supabase/admin";
import { isValidPassword, PASSWORD_REQUIREMENT_TEXT } from "@/lib/password";
import { isValidEmail } from "@/lib/email";
import { checkRateLimit, getClientIp } from "@/lib/rateLimit";
import {
  isValidUsername,
  normalizeUsername,
  USERNAME_REQUIREMENT_TEXT,
} from "@/lib/username";

export interface SignupState {
  error?: string;
  success?: boolean;
}

const EMAIL_DOMAIN = "legacyedu.local";

const RATE_LIMIT_WINDOW_MS = 15 * 60 * 1000;
const RATE_LIMIT_MAX_PER_IP = 10;
const RATE_LIMIT_MESSAGE =
  "너무 많이 시도하셨습니다. 15분 후 다시 시도해주세요.";

async function releaseMemberCode(
  supabase: ReturnType<typeof createAdminClient>,
  codeId: string,
) {
  await supabase
    .from("member_codes")
    .update({ is_used: false, used_at: null })
    .eq("id", codeId);
}

type StaffRole = "teacher" | "assistant";

const ROLE_LABEL: Record<"student" | StaffRole, string> = {
  student: "학생",
  teacher: "강사",
  assistant: "조교",
};

function normalizeName(name: string): string {
  return name.replace(/\s+/g, "");
}

interface CodeRow {
  is_used: boolean;
  role: string;
  member_name: string;
}

// 회원코드가 이 가입에 쓸 수 있는지 판단한다. 문제가 있으면 사용자에게 보여줄
// 문구를, 없으면 null을 돌려준다. 코드를 발급할 때 관리자가 이름도 같이
// 적어 두므로, 입력한 이름이 그것과 같은지까지 본다(띄어쓰기는 무시) - 코드만
// 알아서는 남의 코드로 가입할 수 없게 하는 추가 확인이다. 가입 시점의 선점
// (claimMemberCode)과 화면의 "코드확인"이 같은 기준을 쓰도록 한 곳에 둔다.
function describeCodeProblem(
  codeRow: CodeRow | null,
  expectedRole: "student" | StaffRole,
  name: string,
): string | null {
  if (!codeRow) return "존재하지 않는 코드입니다.";
  if (codeRow.role !== expectedRole) {
    return `${ROLE_LABEL[expectedRole]}용 코드가 아닙니다.`;
  }
  if (codeRow.is_used) return "이미 사용된 코드입니다.";
  if (normalizeName(name) !== normalizeName(codeRow.member_name)) {
    return "회원코드에 등록된 이름과 일치하지 않습니다.";
  }
  return null;
}

// 학생/강사/조교 가입 모두 같은 회원코드 체계를 쓰되, 코드에 박힌 역할과
// 지금 시도하는 가입 화면이 일치하는지 먼저 확인한다. 동시 가입 요청에
// 대비해 계정을 만들기 전에 코드를 원자적으로 선점한다(is_used=false일
// 때만 반영되는 조건부 UPDATE) - 실패하면 releaseMemberCode로 되돌린다.
//
// 코드는 관리자가 직접 입력하는 임의 문자열이라 무제한으로 찍어볼 경우
// 아직 안 쓴 남의 코드를 선점하거나(자동입력되는 이름까지 그 사람 것으로
// 세팅됨) 강사/조교 코드를 알아낼 수 있어, 회원가입 세 화면(학생/강사/
// 조교) 전체에서 IP 기준으로 시도 횟수를 공유해서 제한한다.
async function claimMemberCode(
  supabase: ReturnType<typeof createAdminClient>,
  code: string,
  expectedRole: "student" | StaffRole,
  name: string,
): Promise<{ error: string } | { id: string; memberName: string }> {
  const ip = await getClientIp();
  const ipOk = await checkRateLimit(`member-code-claim:ip:${ip}`, {
    windowMs: RATE_LIMIT_WINDOW_MS,
    max: RATE_LIMIT_MAX_PER_IP,
  });
  if (!ipOk) {
    return { error: RATE_LIMIT_MESSAGE };
  }

  const { data: codeRow, error: codeError } = await supabase
    .from("member_codes")
    .select("id, is_used, role, member_name")
    .eq("code", code)
    .maybeSingle();

  if (codeError) {
    return { error: "코드 확인 중 오류가 발생했습니다." };
  }
  const problem = describeCodeProblem(codeRow, expectedRole, name);
  if (problem || !codeRow) {
    return { error: problem ?? "존재하지 않는 코드입니다." };
  }

  const { data: claimed } = await supabase
    .from("member_codes")
    .update({ is_used: true, used_at: new Date().toISOString() })
    .eq("id", codeRow.id)
    .eq("is_used", false)
    .select("id")
    .maybeSingle();

  if (!claimed) {
    return { error: "이미 사용된 코드입니다." };
  }

  return { id: codeRow.id, memberName: codeRow.member_name };
}

export async function signup(
  _prevState: SignupState,
  formData: FormData,
): Promise<SignupState> {
  const name = String(formData.get("name") ?? "").trim();
  const address = String(formData.get("address") ?? "").trim();
  const phone = String(formData.get("phone") ?? "").trim();
  const guardianPhone = String(formData.get("guardianPhone") ?? "").trim();
  const school = String(formData.get("school") ?? "").trim();
  const grade = String(formData.get("grade") ?? "").trim();
  const email = String(formData.get("email") ?? "").trim();
  const username = normalizeUsername(String(formData.get("username") ?? ""));
  const password = String(formData.get("password") ?? "");
  const memberCode = String(formData.get("memberCode") ?? "").trim();

  if (
    !name ||
    !address ||
    !phone ||
    !guardianPhone ||
    !school ||
    !grade ||
    !email ||
    !username ||
    !password ||
    !memberCode
  ) {
    return { error: "모든 항목을 입력해주세요." };
  }
  if (!isValidEmail(email)) {
    return { error: "이메일 형식이 올바르지 않습니다. (예: example@naver.com)" };
  }
  if (!isValidUsername(username)) {
    return { error: `아이디는 ${USERNAME_REQUIREMENT_TEXT}로 입력해주세요.` };
  }
  if (!isValidPassword(password)) {
    return { error: `비밀번호는 ${PASSWORD_REQUIREMENT_TEXT}로 입력해주세요.` };
  }

  const supabase = createAdminClient();

  const claim = await claimMemberCode(supabase, memberCode, "student", name);
  if ("error" in claim) {
    return { error: claim.error };
  }

  const { data: existingProfile } = await supabase
    .from("profiles")
    .select("id")
    .eq("username", username)
    .maybeSingle();

  if (existingProfile) {
    await releaseMemberCode(supabase, claim.id);
    return { error: "이미 사용 중인 아이디입니다." };
  }

  const { data: authData, error: authError } =
    await supabase.auth.admin.createUser({
      email: `${username}@${EMAIL_DOMAIN}`,
      password,
      email_confirm: true,
    });

  if (authError || !authData.user) {
    await releaseMemberCode(supabase, claim.id);
    return { error: authError?.message ?? "회원가입 중 오류가 발생했습니다." };
  }

  const { error: profileError } = await supabase.from("profiles").insert({
    id: authData.user.id,
    username,
    name,
    phone,
    guardian_phone: guardianPhone,
    address,
    school,
    grade,
    email,
    role: "student",
    member_code_id: claim.id,
  });

  if (profileError) {
    await supabase.auth.admin.deleteUser(authData.user.id);
    await releaseMemberCode(supabase, claim.id);
    return { error: "프로필 저장 중 오류가 발생했습니다." };
  }

  return { success: true };
}

// 강사/조교는 학생과 달리 보호자연락처/주소/학교/학년이 필요 없어
// 최소 정보만 받는다 - 둘 다 같은 흐름이라 화면에서 고른 role을 받아 공유한다.
export async function signupStaffMember(
  _prevState: SignupState,
  formData: FormData,
): Promise<SignupState> {
  const roleValue = String(formData.get("role") ?? "");
  if (roleValue !== "teacher" && roleValue !== "assistant") {
    return { error: "구분을 다시 선택해주세요." };
  }
  const role: StaffRole = roleValue;
  const name = String(formData.get("name") ?? "").trim();
  const address = String(formData.get("address") ?? "").trim();
  const phone = String(formData.get("phone") ?? "").trim();
  const email = String(formData.get("email") ?? "").trim();
  const username = normalizeUsername(String(formData.get("username") ?? ""));
  const password = String(formData.get("password") ?? "");
  const memberCode = String(formData.get("memberCode") ?? "").trim();

  if (!name || !address || !phone || !email || !username || !password || !memberCode) {
    return { error: "모든 항목을 입력해주세요." };
  }
  if (!isValidEmail(email)) {
    return { error: "이메일 형식이 올바르지 않습니다. (예: example@naver.com)" };
  }
  if (!isValidUsername(username)) {
    return { error: `아이디는 ${USERNAME_REQUIREMENT_TEXT}로 입력해주세요.` };
  }
  if (!isValidPassword(password)) {
    return { error: `비밀번호는 ${PASSWORD_REQUIREMENT_TEXT}로 입력해주세요.` };
  }

  const supabase = createAdminClient();

  const claim = await claimMemberCode(supabase, memberCode, role, name);
  if ("error" in claim) {
    return { error: claim.error };
  }

  const { data: existingProfile } = await supabase
    .from("profiles")
    .select("id")
    .eq("username", username)
    .maybeSingle();

  if (existingProfile) {
    await releaseMemberCode(supabase, claim.id);
    return { error: "이미 사용 중인 아이디입니다." };
  }

  const { data: authData, error: authError } =
    await supabase.auth.admin.createUser({
      email: `${username}@${EMAIL_DOMAIN}`,
      password,
      email_confirm: true,
    });

  if (authError || !authData.user) {
    await releaseMemberCode(supabase, claim.id);
    return { error: authError?.message ?? "가입 중 오류가 발생했습니다." };
  }

  // 관리자가 코드 발급 시 입력한 이름을 그대로 쓴다 - 담당 강좌 배정은
  // 강좌 관리 화면에서 별도로 한다.
  const { error: profileError } = await supabase.from("profiles").insert({
    id: authData.user.id,
    username,
    name: claim.memberName,
    phone,
    address,
    email,
    role,
    member_code_id: claim.id,
  });

  if (profileError) {
    await supabase.auth.admin.deleteUser(authData.user.id);
    await releaseMemberCode(supabase, claim.id);
    return { error: "프로필 저장 중 오류가 발생했습니다." };
  }

  return { success: true };
}

export type UsernameCheckResult =
  | { status: "available" }
  | { status: "taken" }
  | { status: "invalid"; message: string }
  | { status: "error"; message: string };

// 가입 화면에서 아이디를 입력하는 동안 쓸 수 있는지 미리 알려준다. 누구나
// 호출할 수 있어서 "이 아이디가 존재하는지"를 알아내는 용도로 악용될 수
// 있으니 IP 기준으로 횟수를 제한한다(학원 와이파이처럼 한 IP를 여럿이
// 쓰는 경우를 감안해 넉넉하게 둔다). 결과는 참고용이고, 실제 중복 여부는
// 가입 시점에 서버가 다시 확인한다.
export async function checkUsernameAvailable(
  rawUsername: string,
): Promise<UsernameCheckResult> {
  const username = normalizeUsername(rawUsername);

  if (!isValidUsername(username)) {
    return {
      status: "invalid",
      message: `아이디는 ${USERNAME_REQUIREMENT_TEXT}로 입력해주세요.`,
    };
  }

  const ip = await getClientIp();
  const ok = await checkRateLimit(`username-check:ip:${ip}`, {
    windowMs: 10 * 60 * 1000,
    max: 60,
  });
  if (!ok) {
    return {
      status: "error",
      message: "확인 요청이 너무 많습니다. 잠시 후 다시 시도해주세요.",
    };
  }

  const supabase = createAdminClient();
  const { data, error } = await supabase
    .from("profiles")
    .select("id")
    .eq("username", username)
    .maybeSingle();

  if (error) {
    return { status: "error", message: "확인 중 오류가 발생했습니다." };
  }

  return data ? { status: "taken" } : { status: "available" };
}

export type MemberCodeCheckResult =
  | { status: "valid" }
  | { status: "invalid"; message: string }
  | { status: "error"; message: string };

// 가입 화면의 "코드확인" - 입력한 이름/구분/코드가 서로 맞는지 가입 전에
// 미리 알려준다. 누구나 호출할 수 있어 코드를 무작위로 찍어보는 데 쓰일 수
// 있으니, 가입 시도(claimMemberCode)와 별개로 IP 기준 횟수를 제한하고,
// 응답에는 코드에 적힌 이름 자체를 절대 담지 않는다(맞다/아니다만 알려줌).
export async function checkMemberCode(
  role: "student" | StaffRole,
  rawName: string,
  rawCode: string,
): Promise<MemberCodeCheckResult> {
  const name = rawName.trim();
  const code = rawCode.trim();

  if (!name) {
    return { status: "invalid", message: "이름을 먼저 입력해주세요." };
  }
  if (!code) {
    return { status: "invalid", message: "회원코드를 입력해주세요." };
  }

  const ip = await getClientIp();
  const ok = await checkRateLimit(`member-code-check:ip:${ip}`, {
    windowMs: RATE_LIMIT_WINDOW_MS,
    max: 20,
  });
  if (!ok) {
    return { status: "error", message: RATE_LIMIT_MESSAGE };
  }

  const supabase = createAdminClient();
  const { data, error } = await supabase
    .from("member_codes")
    .select("is_used, role, member_name")
    .eq("code", code)
    .maybeSingle<CodeRow>();

  if (error) {
    return { status: "error", message: "코드 확인 중 오류가 발생했습니다." };
  }

  const problem = describeCodeProblem(data, role, name);
  return problem
    ? { status: "invalid", message: problem }
    : { status: "valid" };
}
