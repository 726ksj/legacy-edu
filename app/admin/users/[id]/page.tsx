import { notFound } from "next/navigation";
import Link from "next/link";
import { createAdminClient } from "@/lib/supabase/admin";
import { formatDateTime } from "@/lib/formatDateTime";
import EditUserForm from "./EditUserForm";
import DeviceSection from "./DeviceSection";
import DeleteUserButton from "../DeleteUserButton";
import { deleteEnrollment } from "../actions";
import DeleteEnrollmentButton from "./DeleteEnrollmentButton";

export const dynamic = "force-dynamic";

interface EnrollmentRow {
  id: string;
  course_id: string;
  enrolled_at: string;
  courses: { subject: string; title: string } | null;
}

interface DeviceRow {
  id: string;
  user_agent: string | null;
  created_at: string;
  last_seen_at: string;
}

export default async function Page({
  params,
}: {
  params: Promise<{ id: string }>;
}) {
  const { id } = await params;
  const supabase = createAdminClient();
  const { data: user } = await supabase
    .from("profiles")
    .select(
      "id, username, name, phone, guardian_phone, address, school, grade, email, created_at",
    )
    .eq("id", id)
    .maybeSingle();

  if (!user) {
    notFound();
  }

  const [
    { data: enrollments },
    { data: devices },
  ] = await Promise.all([
    supabase
      .from("enrollments")
      .select("id, course_id, enrolled_at, courses(subject, title)")
      .eq("profile_id", id)
      .order("enrolled_at", { ascending: false })
      .returns<EnrollmentRow[]>(),
    supabase
      .from("user_devices")
      .select("id, user_agent, created_at, last_seen_at")
      .eq("user_id", id)
      .order("last_seen_at", { ascending: false })
      .returns<DeviceRow[]>(),
  ]);

  return (
    <div className="flex flex-1 flex-col p-8">
      <Link
        href="/admin/users"
        className="mb-2 text-xs font-medium text-zinc-400 hover:text-brand-dark"
      >
        ← 학생 관리
      </Link>
      <h1 className="text-2xl font-bold text-zinc-900">
        {user.name} 학생 정보
      </h1>
      <p className="mt-2 max-w-2xl text-sm text-zinc-500">
        아이디 {user.username} · 가입일{" "}
        {formatDateTime(user.created_at)}
      </p>

      <div className="mt-6 flex flex-col gap-6">
        <div>
          <h2 className="text-lg font-bold text-zinc-900">계정 정보</h2>
          <div className="mt-3">
            <EditUserForm user={user} />
          </div>
        </div>

        <div>
          <h2 className="text-lg font-bold text-zinc-900">수강 중인 강좌</h2>
          <div className="mt-3 overflow-hidden rounded-lg border border-zinc-200 bg-white">
            {(!enrollments || enrollments.length === 0) && (
              <p className="px-4 py-6 text-center text-sm text-zinc-400">
                수강 중인 강좌가 없습니다.
              </p>
            )}
            {enrollments && enrollments.length > 0 && (
              <ul className="divide-y divide-zinc-100">
                {enrollments.map((enrollment) => (
                  <li
                    key={enrollment.id}
                    className="flex items-center justify-between gap-3 px-4 py-3"
                  >
                    <div>
                      <p className="text-sm font-medium text-zinc-900">
                        [{enrollment.courses?.subject}]{" "}
                        {enrollment.courses?.title}
                      </p>
                      <p className="text-xs text-zinc-400">
                        등록일{" "}
                        {new Date(enrollment.enrolled_at).toLocaleString(
                          "ko-KR",
                        )}
                      </p>
                    </div>
                    <DeleteEnrollmentButton
                      action={deleteEnrollment.bind(null, enrollment.id)}
                    />
                  </li>
                ))}
              </ul>
            )}
          </div>
        </div>

        <div>
          <h2 className="text-lg font-bold text-zinc-900">기기 관리</h2>
          <div className="mt-3">
            <DeviceSection userId={user.id} devices={devices ?? []} />
          </div>
        </div>
      </div>

      <div className="mt-6 rounded-lg border border-red-200 bg-red-50 p-4">
        <p className="text-sm font-semibold text-red-700">위험 구역</p>
        <p className="mt-1 text-xs text-red-600">
          탈퇴 처리하면 로그인 계정과 프로필, 수강 등록 정보가 모두 삭제되며
          되돌릴 수 없습니다.
        </p>
        <div className="mt-3">
          <DeleteUserButton userId={user.id} />
        </div>
      </div>
    </div>
  );
}
