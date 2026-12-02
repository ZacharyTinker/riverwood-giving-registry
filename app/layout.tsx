import './globals.css';
import Branding from './branding';
import type { ReactNode } from 'react';
export const metadata = {title:'Riverwood Giving Registry',description:'Christmas Night at Riverwood'};
export default function Layout({children}:{children:ReactNode}) {return <html lang="en"><body><Branding>{children}</Branding></body></html>}