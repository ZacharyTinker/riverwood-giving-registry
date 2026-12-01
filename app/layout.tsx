import './globals.css';
import type { ReactNode } from 'react';
export const metadata = {title:'Riverwood Giving Registry',description:'Christmas Night at Riverwood'};
export default function Layout({children}:{children:ReactNode}) {return <html lang="en"><body>{children}</body></html>}