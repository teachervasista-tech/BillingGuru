# BillingGuru Documentation

Welcome to BillingGuru documentation! This is a comprehensive Point of Sale (POS) billing application built with Flutter.

## Quick Navigation

- **[Getting Started](./01-getting-started.md)** - Installation and setup instructions
- **[User Guide](./02-user-guide.md)** - Complete guide to using BillingGuru
- **[Features](./03-features.md)** - Detailed feature documentation
- **[Configuration](./04-configuration.md)** - System configuration and settings
- **[Architecture](./05-architecture.md)** - Technical architecture and design patterns
- **[Database Schema](./06-database-schema.md)** - Database structure and relationships
- **[API Reference](./07-api-reference.md)** - Core modules and providers
- **[Troubleshooting](./08-troubleshooting.md)** - Common issues and solutions
- **[Development Guide](./09-development-guide.md)** - Guide for developers
- **[Deployment](./10-deployment.md)** - Build and deployment instructions
- **[Release 4.0.0](./21-release-4.0.0.md)** (in progress) - GST invoices and GSTR-1, UPI/card and split bills, day close and reconciliation, restaurant orders, kitchen tickets and display, recipes and food cost, Zomato/Swiggy orders and payouts ([connector setup](./22-online-orders.md))
- **[Release 3.0.0](./19-release-3.0.0.md)** - Phones bill into the shop PC: QR pairing, same sign-in, live sync ([how it works](./phone-sync.md)); [Google Drive backup](./20-google-drive-backup.md) for phones used on their own
- **[Release 2.0.0](./11-release-2.0.0.md)** - Expenses, profit & loss, customers, returns, in-app settings, backup (start here for 2.0.0)

## Overview

BillingGuru is a powerful, feature-rich Point of Sale application designed for small to medium-sized retail businesses. It provides comprehensive billing, inventory management, sales tracking, and reporting capabilities.

### Key Features

- **Fast Billing** - Quick and intuitive billing interface with barcode scanning
- **Inventory Management** - Track products, stock levels, and categories
- **Sales Analytics** - Real-time sales reports and performance metrics
- **Receipt Printing** - Professional receipt generation with customizable templates
- **Tax Management** - Built-in tax calculation and configuration
- **Multiple Payment Methods** - Support for various payment types
- **Sales History** - Complete transaction history with reprint functionality
- **Dashboard** - Real-time business metrics and insights
- **Expenses & Profit** - Expense tracking, budgets, recurring bills, cost of goods and profit & loss (2.0.0)
- **Customers & Returns** - Customer history, sale voids and item returns (2.0.0)
- **Backup & Restore** - One-file backup of all data and attachments (2.0.0)

### System Requirements

- **Flutter SDK**: ^3.13.2
- **Dart SDK**: Latest stable version
- **Platform**: Windows, iOS, Android, Web (with platform-specific support)
- **Database**: SQLite

### Technology Stack

- **Framework**: Flutter 3.x
- **State Management**: Riverpod
- **Navigation**: GoRouter
- **Database**: SQLite with sqflite
- **PDF/Printing**: pdf package with printing integration
- **Barcode Scanning**: mobile_scanner
- **Charts**: fl_chart for analytics visualization

## Getting Help

For more detailed information on any topic, refer to the specific documentation files listed above. Each file contains:

- Detailed explanations and examples
- Step-by-step instructions
- Best practices and tips
- Troubleshooting sections
- Code samples and configuration examples

## Document Versions

- **Version**: 1.0.0
- **Last Updated**: 2026-11-09
- **Application Version**: 1.0.0+1

---

**Next Step**: Start with [Getting Started](./01-getting-started.md) to set up BillingGuru on your system.
