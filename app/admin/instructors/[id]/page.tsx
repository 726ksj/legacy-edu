import { notFound } from "next/navigation";
import Link from "next/link";
import { createAdminClient } from "@/lib/supabase/admin";
import EditInstructorForm from "./EditInstructorForm";
import { getStaffAccountDetail } from "@/lib/staffAccounts";
import EditStaffAccountForm from "../../_shared/EditStaffAccountForm";
import StaffDeviceSection from "../../_shared/StaffDeviceSection";
import DeleteCourseButton from "../../courses/DeleteCourseButton";
import { deleteCourse } from "../../courses/actions";
import DeleteInstructorButton from "../DeleteInstructorButton";

export const dynamic = "force-dynamic";

export default async function Page({
  params,
}: {
  params: Promise<{ id: string }>;
}) {
  const { id } = await params;
  const supabase = createAdminClient();
  const { data: instructor } = await supabase
    .from("instructors")
    .select("id, name, subject, photo_url, bio, profile_id")
    .eq("id", id)
    .maybeSingle();

  if (!instructor) {
    notFound();
  }

  const account = instructor.profile_id
    ? await getStaffAccountDetail(instructor.profile_id, "teacher")
    : null;
  const { data: cardCourses } = await supabase
    .from("courses")
    .select("id, subject, title")
    .eq("instructor_id", id)
    .order("title", { ascending: true });
  const courseMap = new Map<string, { id: string; subject: string; title: string }>();
  for (const course of [...(cardCourses ?? []), ...(account?.courses ?? [])]) {
    courseMap.set(course.id, course);
  }
  const courses = [...courseMap.values()];
  const { data: devices } = account
    ? await supabase
        .from("user_devices")
        .select("id, user_agent, created_at, last_seen_at")
        .eq("user_id", account.id)
        .order("last_seen_at", { ascending: false })
    : { data: [] };

  return (
    <div className="flex flex-1 flex-col p-8">
      <Link
        href="/admin/instructors"
        className="mb-2 text-xs font-medium text-zinc-400 hover:text-brand-dark"
      >
        ← 강사 관리
      </Link>
      <h1 className="text-2xl font-bold text-zinc-900">
        {instructor.name} 강사 정보
      </h1>

      <div className="mt-6 flex flex-col gap-6">
        <div>
          <h2 className="text-lg font-bold text-zinc-900">계정 정보</h2>
          <div className="mt-3">
            {account ? (
              <EditStaffAccountForm role="teacher" account={account} />
            ) : (
              <p className="rounded-lg border border-zinc-200 bg-white px-4 py-6 text-center text-sm text-zinc-400">
                연결된 강사 계정이 없습니다.
              </p>
            )}
          </div>
        </div>

        <div>
          <h2 className="text-lg font-bold text-zinc-900">강사 프로필</h2>
          <div className="mt-3">
            <EditInstructorForm instructor={instructor} />
          </div>
        </div>

        <div>
          <h2 className="text-lg font-bold text-zinc-900">담당 강좌</h2>
          <div className="mt-3 overflow-hidden rounded-lg border border-zinc-200 bg-white">
            {courses.length === 0 ? (
              <p className="px-4 py-6 text-center text-sm text-zinc-400">
                담당 강좌가 없습니다.
              </p>
            ) : (
              <ul className="divide-y divide-zinc-100">
                {courses.map((course) => (
                  <li
                    key={course.id}
                    className="flex items-center justify-between gap-3 px-4 py-3"
                  >
                    <p className="text-sm font-medium text-zinc-900">
                      [{course.subject}] {course.title}
                    </p>
                    <DeleteCourseButton
                      action={deleteCourse.bind(null, course.id)}
                    />
                  </li>
                ))}
              </ul>
            )}
          </div>
        </div>

        {account && (
          <div>
            <h2 className="text-lg font-bold text-zinc-900">기기 관리</h2>
            <div className="mt-3">
              <StaffDeviceSection
                role="teacher"
                userId={account.id}
                devices={devices ?? []}
              />
            </div>
          </div>
        )}
      </div>

      <div className="mt-6 rounded-lg border border-red-200 bg-red-50 p-4">
        <p className="text-sm font-semibold text-red-700">위험 구역</p>
        <p className="mt-1 text-xs text-red-600">
          삭제하면 이 강사를 연결한 강좌에서 강사 정보가 사라집니다.
        </p>
        <div className="mt-3">
          <DeleteInstructorButton instructorId={instructor.id} />
        </div>
      </div>
    </div>
  );
}
