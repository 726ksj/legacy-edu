"use client";

import { useTransition } from "react";

export default function DeleteCourseButton({
  action,
}: {
  action: () => Promise<{ error?: string } | void>;
}) {
  const [isPending, startTransition] = useTransition();

  return (
    <form
      onSubmit={(e) => {
        e.preventDefault();
        if (
          !window.confirm(
            "이 강좌를 삭제할까요? 강좌에 속한 모든 차시(영상)와 수강 등록 정보도 함께 삭제됩니다.",
          )
        ) {
          return;
        }
        startTransition(async () => {
          const result = await action();
          if (result && result.error) {
            window.alert(result.error);
          }
        });
      }}
    >
      <button
        type="submit"
        disabled={isPending}
        className="text-xs font-semibold text-red-500 hover:text-red-600 disabled:opacity-60"
      >
        {isPending ? "삭제 중..." : "삭제"}
      </button>
    </form>
  );
}
