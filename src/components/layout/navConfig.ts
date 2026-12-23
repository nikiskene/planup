//src/components/layout/navConfig.ts

import {
  CheckSquare,
  HandCoins,
  Lightbulb,
  Home,
  NotebookPen,
  AudioLines,
  QrCode,
  FileDown,
  Settings,
  ShoppingCart,
  Users,
  Search,
  Send,
  Mail,
  Building2,
  BarChart3,
} from 'lucide-react';
import type { NavItem } from './navTypes';

export const HOME_NAV_ITEMS: NavItem[] = [
  { label: 'Home', href: '/inbox', icon: Home },
  { label: 'Shopping List', href: '/shopping', icon: ShoppingCart },
];

export const WORK_NAV_ITEMS: NavItem[] = [
  { label: 'Tasks', href: '/tasks', icon: CheckSquare },
  { label: 'Notes', href: '/notes', icon: NotebookPen },
  { label: 'Meetings', href: '/meetings', icon: AudioLines },
  { label: 'Dues', href: '/dues', icon: HandCoins },
  { label: 'Mail settings', href: '/settings/mail', icon: Mail },
  { label: 'Settings', href: '/settings', icon: Settings },
  { label: 'Feature requests', href: '/features', icon: Lightbulb },
];

export const CRM_NAV_ITEMS: NavItem[] = [
  { label: 'Leads', href: '/crm/contacts', icon: Users },
  { label: 'Companies', href: '/crm/companies', icon: Building2 },
  { label: 'Find prospects', href: '/crm/prospects', icon: Search },
  { label: 'Campaigns', href: '/crm/campaigns', icon: Send },
  { label: 'Analytics', href: '/crm/analytics', icon: BarChart3 },
  { label: 'Opportunities', href: '/crm/deals', icon: HandCoins },
];

export const TOOLS_NAV_ITEMS: NavItem[] = [
  { label: 'QR Codes', href: '/qr', icon: QrCode },
  { label: 'Compress Files', href: '/tools/compress', icon: FileDown },
];
