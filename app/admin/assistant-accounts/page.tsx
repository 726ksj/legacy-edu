import { getStaffAccounts } from "@/lib/staffAccounts";
import StaffAccountsTable from "../_shared/StaffAccountsTable";

export const dynamic = "force-dynamic";

export default async function Page() {
  const accounts = await getStaffAccounts("assistant");

  return (
    <div className="flex flex-1 flex-col p-8">
      <h1 className="text-2xl font-bold text-zinc-900">조교 관리</h1>
      <StaffAccountsTable
        accounts={accounts}
        basePath="/admin/assistant-accounts"
      />
    </div>
  );
}
