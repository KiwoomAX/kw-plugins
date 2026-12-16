import type { CSSProperties, HTMLAttributes, ReactNode } from 'react';
import { cx } from './cx';

/* 불러오는 동안 값 대신 놓는 회색 막대. 움직이지 않는다. 값이 올 자리의 실제 크기로 두어
   값이 들어와도 화면이 흔들리지 않게 한다. 화면 읽기 프로그램에는 읽히지 않는다. */
export type SkeletonProps = HTMLAttributes<HTMLSpanElement> & {
  width?: CSSProperties['width'];
  height?: CSSProperties['height'];
};

export function Skeleton({ width = '100%', height = 14, className, style, ...rest }: SkeletonProps) {
  return <span aria-hidden="true" className={cx('kw-skeleton', className)} style={{ width, height, ...style }} {...rest} />;
}

/* 불러오는 구획. 무엇을 불러오는지 적은 한 줄(note) 아래에 그 구획 모양대로 Skeleton 을 놓는다.
   예: <Loading note="운용 현황을 불러오는 중입니다"><Skeleton width={120} /></Loading> */
export type LoadingProps = HTMLAttributes<HTMLDivElement> & {
  note: ReactNode;
};

export function Loading({ note, className, children, ...rest }: LoadingProps) {
  return (
    <div className={cx('kw-loading', className)} aria-busy="true" {...rest}>
      <p className="kw-loading__note" role="status">{note}</p>
      {children}
    </div>
  );
}
