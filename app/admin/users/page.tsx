import { createAdminClient } from "@/lib/supabase/admin";
import { isAdminUsername } from "@/lib/courseStudents";
import UsersTable from "./UsersTable";

export const dynamic = "force-dynamic";

export default async function Page() {
  const supabase = createAdminClient();
  const { data: users, error } = await supabase
    .from("profiles")
    .select("id, username, name, phone, school, grade")
    .eq("role", "student")
    .order("created_at", { ascending: false });

  return (
    <div className="flex flex-1 flex-col p-8">
      <h1 className="text-2xl font-bold text-zinc-900">학생 관리</h1>
      {error && (
        <p className="mt-6 text-sm font-medium text-red-500">
          목록을 불러오지 못했습니다: {error.message}
        </p>
      )}

      <UsersTable
        users={(users ?? [])
          .filter((u) => !isAdminUsername(u.username))
          .map(({ id, username, name, phone, school, grade }) => ({
          id,
          username,
          name,
          phone,
          school,
          grade,
        }))}
      />
    </div>
  );
}
