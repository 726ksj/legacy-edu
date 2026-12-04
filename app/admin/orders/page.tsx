import { createAdminClient } from "@/lib/supabase/admin";
import { formatDateTime } from "@/lib/formatDateTime";
import RefundButton from "./RefundButton";

export const dynamic = "force-dynamic";

interface AdminOrderRow {
  id: string;
  amount: number;
  status: string;
  created_at: string;
  paid_at: string | null;
  profiles: { name: string; username: string } | null;
  order_items: { id: string; price: number; courses: { title: string } | null }[];
}

const STATUS_LABEL: Record<string, string> = {
  pending: "결제 대기",
  paid: "결제 완료",
  failed: "결제 실패",
  cancelled: "취소됨",
  refunded: "환불됨",
};

export default async function AdminOrdersPage() {
  const supabase = createAdminClient();
  const { data: orders } = await supabase
    .from("orders")
    .select(
      "id, amount, status, created_at, paid_at, profiles(name, username), order_items(id, price, courses(title))",
    )
    .order("created_at", { ascending: false })
    .returns<AdminOrderRow[]>();

  // 한 주문에 강좌가 여러 개면 강좌별로 한 줄씩 보여준다. 같은 주문의
  // 줄들은 결제일이 같다.
  const rows = (orders ?? []).flatMap((order) => {
    if (order.order_items.length === 0) {
      return [
        {
          key: order.id,
          order,
          title: "-",
          price: order.amount,
          itemCount: 0,
        },
      ];
    }
    return order.order_items.map((item) => ({
      key: item.id,
      order,
      title: item.courses?.title ?? "-",
      price: item.price,
      itemCount: order.order_items.length,
    }));
  });

  return (
    <div className="flex flex-1 flex-col p-8">
      <h1 className="text-2xl font-bold text-zinc-900">주문/결제 관리</h1>
      <div className="mt-6 overflow-x-auto rounded-lg border border-zinc-200 bg-white">
        <table className="w-full text-left text-sm">
          <thead className="bg-zinc-50 text-xs font-semibold text-zinc-500">
            <tr>
              <th className="px-4 py-3">학생</th>
              <th className="px-4 py-3">강좌</th>
              <th className="px-4 py-3">금액</th>
              <th className="px-4 py-3">상태</th>
              <th className="px-4 py-3">결제일</th>
              <th className="px-4 py-3" />
            </tr>
          </thead>
          <tbody className="divide-y divide-zinc-100">
            {rows.map(({ key, order, title, price, itemCount }) => (
              <tr key={key}>
                <td className="whitespace-nowrap px-4 py-3 text-zinc-700">
                  {order.profiles?.name ?? "-"}
                  <span className="ml-1 text-xs text-zinc-400">
                    ({order.profiles?.username ?? "-"})
                  </span>
                </td>
                <td className="whitespace-nowrap px-4 py-3 text-zinc-700">
                  {title}
                </td>
                <td className="whitespace-nowrap px-4 py-3 text-zinc-700">
                  {price.toLocaleString()}원
                </td>
                <td className="whitespace-nowrap px-4 py-3 text-zinc-500">
                  {STATUS_LABEL[order.status] ?? order.status}
                </td>
                <td className="whitespace-nowrap px-4 py-3 text-zinc-500">
                  {order.paid_at ? formatDateTime(order.paid_at) : "-"}
                </td>
                <td className="whitespace-nowrap px-4 py-3 text-right">
                  {order.status === "paid" && (
                    <RefundButton orderId={order.id} itemCount={itemCount} />
                  )}
                </td>
              </tr>
            ))}
            {rows.length === 0 && (
              <tr>
                <td
                  colSpan={6}
                  className="px-4 py-8 text-center text-zinc-400"
                >
                  주문 내역이 없습니다.
                </td>
              </tr>
            )}
          </tbody>
        </table>
      </div>
    </div>
  );
}
